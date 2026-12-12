import SwiftUI
import UIKit

// MARK: - Reusable Gaming OLED Card & Pill Modifiers

struct GamingCardModifier: ViewModifier {
    var glowing: Bool = false
    func body(content: Content) -> some View {
        content
            .padding(15)
            .background(NexusTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(glowing ? NexusTheme.primary.opacity(0.65) : NexusTheme.border, lineWidth: 1)
            )
    }
}

extension View {
    func gamingCard(glowing: Bool = false) -> some View {
        modifier(GamingCardModifier(glowing: glowing))
    }
}

struct PillTag: View {
    let text: String
    var color: Color = NexusTheme.primary
    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.20))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

// MARK: - TAB 1: EXPLORE HOME VIEW

struct ExploreHomeView: View {
    @EnvironmentObject var store: NexusStoreModel
    @Binding var selectedTab: Int
    @State private var boardTab: Int = 0
    @State private var showFloatingNotice: Bool = false

    private var totalRobuxStock: Int {
        store.robuxTiers.reduce(0) { $0 + $1.stock_robux }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Clean Hero Showcase (Zero cluttered top strips)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            PillTag(text: "AES-256 Bảo Mật", color: NexusTheme.emerald)
                            Spacer()
                            PillTag(text: String(format: "%.1f ★ (%d)", store.reviewSummary.average, store.reviewSummary.count), color: NexusTheme.amber)
                        }
                        Text("Mua Robux & Cày Thuê Nhanh, Sạch, Rõ Ràng")
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(.white)
                        Text("Nạp Robux 120H tự tính chuẩn thuế 30% không cần mật khẩu · Cày thuê Blox Fruits có ảnh bằng chứng · Kho Acc giao liền 1 giây.")
                            .font(.footnote)
                            .foregroundStyle(NexusTheme.textMuted)

                        HStack(spacing: 10) {
                            Button {
                                selectedTab = 1
                            } label: {
                                Label("Mua Robux", systemImage: "cube.fill")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(NexusTheme.primary)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            Button {
                                selectedTab = 2
                            } label: {
                                Label("Cày Thuê & Acc", systemImage: "bolt.fill")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(NexusTheme.emerald)
                                    .foregroundStyle(Color.black)
                                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                        }

                        HStack(spacing: 10) {
                            statMini(title: "Kho Robux", value: "\(totalRobuxStock) R$", color: NexusTheme.emerald)
                            statMini(title: "Số Dư Ví", value: NexusTheme.vnd(store.currentUser?.balance ?? 0), color: NexusTheme.secondary)
                        }
                    }
                    .padding(18)
                    .background(NexusTheme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(NexusTheme.border, lineWidth: 1)
                    )

                    // Hot Boosting Preview
                    sectionHeader(title: "Gói Cày Thuê Nổi Bật", icon: "bolt.fill", color: NexusTheme.primary) {
                        selectedTab = 2
                    }
                    ForEach(store.boostPackages.prefix(4)) { pkg in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                PillTag(text: pkg.category, color: NexusTheme.primary)
                                if !pkg.badge.isEmpty {
                                    PillTag(text: pkg.badge, color: NexusTheme.amber)
                                }
                                Spacer()
                                Text("Đã cày \(pkg.sold_count)")
                                    .font(.caption2)
                                    .foregroundStyle(NexusTheme.textMuted)
                            }
                            Text(pkg.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                            Text(pkg.requirement)
                                .font(.caption)
                                .foregroundStyle(NexusTheme.amber)
                            HStack {
                                Text(NexusTheme.vnd(pkg.price_vnd))
                                    .font(.system(.subheadline, design: .monospaced).weight(.bold))
                                    .foregroundStyle(NexusTheme.emerald)
                                Spacer()
                                Button {
                                    selectedTab = 2
                                } label: {
                                    Text("Đặt Cày →")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(NexusTheme.primary)
                                        .foregroundStyle(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }
                            }
                        }
                        .gamingCard()
                    }

                    // SINGLE UNIFIED BOARD (1 Bảng Duy Nhất)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Bảng Hoạt Động & Lưu Ý")
                            .font(.headline)
                            .foregroundStyle(.white)

                        Picker("Bảng", selection: $boardTab) {
                            Text("Đơn Mới").tag(0)
                            Text("Đánh Giá").tag(1)
                            Text("Lưu Ý").tag(2)
                        }
                        .pickerStyle(.segmented)

                        if boardTab == 0 {
                            if store.recentOrders.isEmpty {
                                Text("Các đơn đặt mới sẽ hiển thị tại bảng này.")
                                    .font(.caption)
                                    .foregroundStyle(NexusTheme.textMuted)
                            } else {
                                ForEach(store.recentOrders.prefix(5)) { ro in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("\(ro.user_masked) đặt \(ro.item_title)")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.white)
                                            Text(NexusTheme.timeAgo(ro.created_at))
                                                .font(.caption2)
                                                .foregroundStyle(NexusTheme.textMuted)
                                        }
                                        Spacer()
                                        Text(NexusTheme.vnd(ro.price_vnd))
                                            .font(.caption.monospaced().weight(.bold))
                                            .foregroundStyle(NexusTheme.emerald)
                                    }
                                    .padding(.vertical, 3)
                                }
                            }
                        } else if boardTab == 1 {
                            ForEach(store.reviews.prefix(4)) { rv in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(rv.username_masked).font(.caption.weight(.bold)).foregroundStyle(.white)
                                        Spacer()
                                        Text(String(repeating: "★", count: max(1, rv.rating))).font(.caption2).foregroundStyle(NexusTheme.amber)
                                    }
                                    Text(rv.comment).font(.caption).foregroundStyle(NexusTheme.textMuted)
                                }
                                .padding(.vertical, 3)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("1. Gửi kèm Mã Dự Phòng 2FA khi đặt Cày Thuê để Shop vào cày ngay.")
                                Text("2. Không vào đè game khi đơn đang ở trạng thái Đang Cày.")
                                Text("3. Đơn chưa đủ điều kiện được hoàn 100% tiền về ví tự động.")
                            }
                            .font(.caption)
                            .foregroundStyle(NexusTheme.textMuted)
                        }
                    }
                    .gamingCard()
                }
                .padding(16)
            }
            .background(NexusTheme.bg.ignoresSafeArea())
            .navigationTitle(store.shop.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showFloatingNotice = true
                    } label: {
                        Image(systemName: "bell.fill")
                            .foregroundStyle(NexusTheme.secondary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        selectedTab = 3
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "creditcard.fill")
                            Text(NexusTheme.vnd(store.currentUser?.balance ?? 0))
                                .font(.caption.monospaced().weight(.bold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(NexusTheme.emerald.opacity(0.18))
                        .foregroundStyle(NexusTheme.emerald)
                        .clipShape(Capsule())
                    }
                }
            }
            .refreshable {
                await store.bootstrapAll()
            }
            .sheet(isPresented: $showFloatingNotice) {
                VStack(alignment: .leading, spacing: 14) {
                    PillTag(text: "Thông Báo Nổi", color: NexusTheme.emerald)
                    Text("Thông Báo Từ \(store.shop.name)")
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(.white)
                    Text(store.shop.announcement.isEmpty ? "Chào mừng bạn đến với hệ thống NexusBlx!" : store.shop.announcement)
                        .font(.subheadline)
                        .foregroundStyle(NexusTheme.textPrimary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(NexusTheme.bgDeep)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text("Giờ hoạt động: \(store.shop.working_hours)")
                        .font(.caption)
                        .foregroundStyle(NexusTheme.textMuted)
                    Button {
                        showFloatingNotice = false
                    } label: {
                        Text("Đã Hiểu")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(NexusTheme.primary)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(22)
                .background(NexusTheme.card.ignoresSafeArea())
                .presentationDetents([.medium])
            }
        }
    }

    private func statMini(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(.subheadline, design: .monospaced).weight(.bold))
                .foregroundStyle(color)
            Text(title)
                .font(.caption2)
                .foregroundStyle(NexusTheme.textMuted)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NexusTheme.bg.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func sectionHeader(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        HStack {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(.white)
            Spacer()
            Button("Xem hết", action: action)
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
        }
    }
}

// MARK: - TAB 2: ROBUX 120H / GROUP CONFIGURATOR

struct RobuxOrderView: View {
    @EnvironmentObject var store: NexusStoreModel
    @Binding var selectedTab: Int

    @State private var selectedTierId: Int = 0
    @State private var robloxUsername: String = ""
    @State private var verifiedProfile: RobloxProfile? = nil
    @State private var isLookingUp: Bool = false
    @State private var robuxNetText: String = "350"
    @State private var gamepassName: String = ""
    @State private var isPreorder: Bool = false
    @State private var isSubmitting: Bool = false

    private var activeTier: RobuxTier? {
        store.robuxTiers.first(where: { $0.id == selectedTierId }) ?? store.robuxTiers.first
    }

    private var netRobux: Int {
        max(10, Int(robuxNetText) ?? 100)
    }

    private var grossRobux: Int {
        NexusTheme.grossRobux(forNet: netRobux, requiresTax: activeTier?.requires_tax_30 ?? true)
    }

    private var finalPriceVnd: Int {
        guard let tier = activeTier else { return 0 }
        let base = Int(ceil((Double(netRobux) / 1000.0) * Double(tier.rate_per_1000)))
        let vip = store.currentUser?.vip_discount_pct ?? 0
        let pre = isPreorder ? tier.preorder_discount_pct : 0
        let disc = min(20, vip + pre)
        return max(1000, Int(round(Double(base) * Double(100 - disc) / 100.0)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("1. Chọn Hình Thức Nạp Robux")
                        .font(.headline)
                        .foregroundStyle(.white)

                    ForEach(store.robuxTiers) { tier in
                        let isSel = (activeTier?.id == tier.id)
                        Button {
                            selectedTierId = tier.id
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(tier.title)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                    Spacer()
                                    PillTag(text: "Kho: \(tier.stock_robux) R$", color: NexusTheme.emerald)
                                }
                                Text(tier.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(NexusTheme.textMuted)
                                    .multilineTextAlignment(.leading)
                                HStack {
                                    Text("\(NexusTheme.vnd(tier.rate_per_1000)) / 1.000 R$")
                                        .font(.caption.monospaced().weight(.bold))
                                        .foregroundStyle(NexusTheme.secondary)
                                    Spacer()
                                    Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isSel ? NexusTheme.primary : NexusTheme.textMuted)
                                }
                            }
                            .gamingCard(glowing: isSel)
                        }
                        .buttonStyle(.plain)
                    }

                    // Step 2: Roblox Username & Calculator
                    VStack(alignment: .leading, spacing: 12) {
                        Text("2. Kiểm Tra Tài Khoản Roblox & Số Lượng")
                            .font(.headline)
                            .foregroundStyle(.white)

                        HStack(spacing: 8) {
                            TextField("Nhập Username Roblox (VD: Builderman)", text: $robloxUsername)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(12)
                                .background(NexusTheme.bgDeep)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .foregroundStyle(.white)

                            Button {
                                Task { await verifyUsername() }
                            } label: {
                                if isLookingUp {
                                    ProgressView().tint(.white)
                                        .frame(width: 84, height: 44)
                                } else {
                                    Text("Kiểm tra")
                                        .font(.subheadline.weight(.bold))
                                        .frame(width: 88, height: 44)
                                }
                            }
                            .background(NexusTheme.primary)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }

                        if let prof = verifiedProfile {
                            HStack(spacing: 12) {
                                if let url = URL(string: prof.avatar_url), !prof.avatar_url.isEmpty {
                                    AsyncImage(url: url) { img in
                                        img.resizable().scaledToFill()
                                    } placeholder: {
                                        ProgressView()
                                    }
                                    .frame(width: 46, height: 46)
                                    .clipShape(Circle())
                                } else {
                                    Image(systemName: "person.crop.circle.badge.checkmark")
                                        .font(.title2)
                                        .foregroundStyle(NexusTheme.emerald)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(prof.display_name)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                    Text("@\(prof.username)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(NexusTheme.emerald)
                                }
                                Spacer()
                                PillTag(text: "Hợp lệ", color: NexusTheme.emerald)
                            }
                            .padding(10)
                            .background(NexusTheme.emerald.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Số Robux thực nhận về ví (R$)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(NexusTheme.textMuted)
                            TextField("350", text: $robuxNetText)
                                .keyboardType(.numberPad)
                                .font(.system(.body, design: .monospaced).weight(.bold))
                                .padding(12)
                                .background(NexusTheme.bgDeep)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .foregroundStyle(.white)
                        }

                        TextField("Tên Gamepass hoặc ghi chú (Tuỳ chọn)", text: $gamepassName)
                            .padding(12)
                            .background(NexusTheme.bgDeep)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .foregroundStyle(.white)

                        if let tier = activeTier, tier.preorder_discount_pct > 0 {
                            Toggle(isOn: $isPreorder) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Đặt trước (Pre-order) -\(tier.preorder_discount_pct)%")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                    Text("Duyệt trong 12h–24h với giá ưu đãi hơn")
                                        .font(.caption2)
                                        .foregroundStyle(NexusTheme.textMuted)
                                }
                            }
                            .tint(NexusTheme.primary)
                        }
                    }
                    .gamingCard()

                    // Step 3: Invoice & 30% Tax Breakdown
                    VStack(alignment: .leading, spacing: 10) {
                        Text("3. Hoá Đơn & Giá Đặt Gamepass")
                            .font(.headline)
                            .foregroundStyle(.white)

                        HStack {
                            Text("Robux thực nhận:")
                                .foregroundStyle(NexusTheme.textMuted)
                            Spacer()
                            Text("\(netRobux) R$")
                                .font(.body.monospaced().weight(.bold))
                                .foregroundStyle(NexusTheme.emerald)
                        }
                        HStack {
                            Text("Giá Gamepass cần đặt (Bù 30% thuế):")
                                .foregroundStyle(NexusTheme.textMuted)
                            Spacer()
                            Text("\(grossRobux) R$")
                                .font(.body.monospaced().weight(.heavy))
                                .foregroundStyle(NexusTheme.amber)
                        }
                        Divider().overlay(NexusTheme.border)
                        HStack {
                            Text("Tổng thanh toán:")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text(NexusTheme.vnd(finalPriceVnd))
                                .font(.title3.monospaced().weight(.heavy))
                                .foregroundStyle(NexusTheme.emerald)
                        }

                        Button {
                            Task { await placeOrder() }
                        } label: {
                            HStack {
                                if isSubmitting { ProgressView().tint(.black) }
                                Label("Thanh Toán & Báo Chủ Shop Ngay", systemImage: "checkmark.seal.fill")
                                    .font(.subheadline.weight(.heavy))
                            }
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(NexusTheme.emerald)
                            .foregroundStyle(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .disabled(isSubmitting)
                    }
                    .gamingCard(glowing: true)
                }
                .padding(16)
            }
            .background(NexusTheme.bg.ignoresSafeArea())
            .navigationTitle("Mua Robux Chính Hãng")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func verifyUsername() async {
        let clean = robloxUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            store.showToast("Vui lòng nhập Username Roblox!", isError: true)
            return
        }
        isLookingUp = true
        defer { isLookingUp = false }
        do {
            let prof = try await store.lookupRoblox(username: clean)
            verifiedProfile = prof
            robloxUsername = prof.username
        } catch {
            verifiedProfile = nil
            store.showToast(error.localizedDescription, isError: true)
        }
    }

    private func placeOrder() async {
        guard store.currentUser != nil else {
            selectedTab = 4
            store.showToast("Vui lòng đăng nhập tài khoản trước khi mua!", isError: true)
            return
        }
        guard let tier = activeTier else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        let ok = await store.buyRobux(
            tierId: tier.id,
            robloxUsername: robloxUsername.trimmingCharacters(in: .whitespacesAndNewlines),
            robuxAmount: netRobux,
            gamepassName: gamepassName,
            isPreorder: isPreorder
        )
        if ok {
            selectedTab = 4
        }
    }
}

// MARK: - TAB 3: BOOSTING WIZARD & INSTANT VAULT

struct BoostAndVaultView: View {
    @EnvironmentObject var store: NexusStoreModel
    @Binding var selectedTab: Int

    @State private var mode: Int = 0 // 0 = Boost, 1 = Vault
    @State private var chosenBoost: StoreProduct? = nil
    @State private var rbxUser: String = ""
    @State private var rbxPass: String = ""
    @State private var rbx2fa: String = ""
    @State private var note: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Chế độ", selection: $mode) {
                        Text("Cày Thuê Blox Fruits").tag(0)
                        Text("Kho Acc & Key 1s").tag(1)
                    }
                    .pickerStyle(.segmented)

                    if mode == 0 {
                        ForEach(store.boostPackages) { pkg in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    PillTag(text: pkg.category, color: NexusTheme.secondary)
                                    if !pkg.badge.isEmpty {
                                        PillTag(text: pkg.badge, color: NexusTheme.accent)
                                    }
                                    Spacer()
                                    Text("Đã bán \(pkg.sold_count)")
                                        .font(.caption2)
                                        .foregroundStyle(NexusTheme.textMuted)
                                }
                                Text(pkg.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                Text(pkg.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(NexusTheme.textMuted)
                                Text(pkg.requirement)
                                    .font(.caption)
                                    .foregroundStyle(NexusTheme.amber)
                                HStack {
                                    Text(NexusTheme.vnd(pkg.price_vnd))
                                        .font(.subheadline.monospaced().weight(.bold))
                                        .foregroundStyle(NexusTheme.emerald)
                                    Spacer()
                                    Button {
                                        if store.currentUser == nil {
                                            selectedTab = 4
                                            store.showToast("Hãy đăng nhập trước khi đặt đơn cày!", isError: true)
                                        } else {
                                            chosenBoost = pkg
                                        }
                                    } label: {
                                        Label("Đặt Cày Ngay", systemImage: "bolt.fill")
                                            .font(.caption.weight(.bold))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 9)
                                            .background(NexusTheme.accent)
                                            .foregroundStyle(.white)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                }
                            }
                            .gamingCard()
                        }
                    } else {
                        ForEach(store.vaultProducts) { prod in
                            let inStock = prod.stock_available > 0
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    PillTag(text: prod.category, color: NexusTheme.secondary)
                                    Spacer()
                                    PillTag(
                                        text: inStock ? "Còn \(prod.stock_available) trong kho" : "Tạm hết kho",
                                        color: inStock ? NexusTheme.emerald : NexusTheme.accent
                                    )
                                }
                                Text(prod.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                Text(prod.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(NexusTheme.textMuted)
                                HStack {
                                    Text(NexusTheme.vnd(prod.price_vnd))
                                        .font(.subheadline.monospaced().weight(.bold))
                                        .foregroundStyle(NexusTheme.emerald)
                                    Spacer()
                                    Button {
                                        if store.currentUser == nil {
                                            selectedTab = 4
                                            store.showToast("Vui lòng đăng nhập để mua Acc/Key tự động!", isError: true)
                                        } else {
                                            Task { await store.buyVault(productId: prod.id) }
                                        }
                                    } label: {
                                        Label(inStock ? "Mua Nhận Liền 1s" : "Chờ Bổ Sung", systemImage: "lock.open.fill")
                                            .font(.caption.weight(.heavy))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 9)
                                            .background(inStock ? NexusTheme.emerald : Color.gray.opacity(0.3))
                                            .foregroundStyle(inStock ? Color.black : NexusTheme.textMuted)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                    .disabled(!inStock)
                                }
                            }
                            .gamingCard()
                        }
                    }
                }
                .padding(16)
            }
            .background(NexusTheme.bg.ignoresSafeArea())
            .navigationTitle(mode == 0 ? "Cày Thuê Blox Fruits" : "Kho Acc & Key 1 Giây")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $chosenBoost) { pkg in
                NavigationStack {
                    Form {
                        Section("Gói đã chọn") {
                            Text(pkg.title).font(.headline)
                            Text(pkg.requirement).font(.caption).foregroundStyle(.orange)
                            Text("Thanh toán: \(NexusTheme.vnd(pkg.price_vnd))").font(.subheadline.monospaced().bold())
                        }
                        Section("Thông tin Acc (Mã hoá bảo mật AES-256-GCM)") {
                            TextField("Tài khoản Roblox (Username)", text: $rbxUser)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            SecureField("Mật khẩu Roblox", text: $rbxPass)
                            TextField("Mã Dự Phòng 2FA (Backup Code 9 số)", text: $rbx2fa)
                                .textInputAutocapitalization(.never)
                            TextField("Ghi chú thêm cho Shop", text: $note)
                        }
                        Section {
                            Button {
                                Task {
                                    let ok = await store.buyBoost(
                                        packageId: pkg.id,
                                        robloxUser: rbxUser,
                                        robloxPass: rbxPass,
                                        backup2fa: rbx2fa,
                                        note: note
                                    )
                                    if ok {
                                        rbxPass = ""
                                        rbx2fa = ""
                                        chosenBoost = nil
                                        selectedTab = 4
                                    }
                                }
                            } label: {
                                Text("Xác Nhận Thanh Toán & Báo Chuông Chủ Shop")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .navigationTitle("Đặt Đơn Cày Thuê")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Đóng") { chosenBoost = nil }
                        }
                    }
                }
            }
            .sheet(item: $store.deliveredSecretOrder) { ord in
                VStack(spacing: 16) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(NexusTheme.emerald)
                    Text("Giao Tự Động Thành Công!")
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(.white)
                    Text(ord.item_title)
                        .font(.subheadline)
                        .foregroundStyle(NexusTheme.textMuted)
                    Text(ord.delivered_secret)
                        .font(.system(.callout, design: .monospaced).weight(.bold))
                        .foregroundStyle(NexusTheme.emerald)
                        .padding(14)
                        .frame(maxWidth: .infinity)
                        .background(NexusTheme.bgDeep)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Button {
                        UIPasteboard.general.string = ord.delivered_secret
                        store.showToast("Đã sao chép Tài khoản / Key!")
                    } label: {
                        Label("Sao Chép Ngay", systemImage: "doc.on.doc.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(NexusTheme.emerald)
                            .foregroundStyle(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    Button("Đóng") { store.deliveredSecretOrder = nil }
                        .foregroundStyle(NexusTheme.textMuted)
                }
                .padding(24)
                .background(NexusTheme.card.ignoresSafeArea())
                .presentationDetents([.medium])
            }
        }
    }
}
