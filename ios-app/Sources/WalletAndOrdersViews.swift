import SwiftUI
import UIKit

// MARK: - TAB 4: WALLET & VIETQR TOP-UP

struct WalletTopUpView: View {
    @EnvironmentObject var store: NexusStoreModel
    @Binding var selectedTab: Int

    @State private var method: Int = 0 // 0 = VietQR Bank, 1 = Scratch Card
    @State private var bankAmount: Int = 50000
    @State private var telco: String = "VIETTEL"
    @State private var cardAmount: Int = 50000
    @State private var serial: String = ""
    @State private var pin: String = ""

    private let presets = [20000, 50000, 100000, 200000, 500000]
    private let telcos = ["VIETTEL", "VINAPHONE", "MOBIFONE", "ZING", "GARENA"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Balance Header Card
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Số Dư Ví Hiện Tại")
                                .font(.caption)
                                .foregroundStyle(NexusTheme.textMuted)
                            Text(NexusTheme.vnd(store.currentUser?.balance ?? 0))
                                .font(.title2.monospaced().weight(.heavy))
                                .foregroundStyle(NexusTheme.emerald)
                            if let u = store.currentUser {
                                PillTag(text: "\(u.vip_tier) · Giảm \(u.vip_discount_pct)%", color: NexusTheme.amber)
                            }
                        }
                        Spacer()
                        Image(systemName: "wallet.pass.fill")
                            .font(.largeTitle)
                            .foregroundStyle(NexusTheme.primary)
                    }
                    .gamingCard(glowing: true)

                    Picker("Phương thức nạp", selection: $method) {
                        Text("Ngân Hàng VietQR (0% Phí)").tag(0)
                        Text("Thẻ Cào (-\(store.shop.card_fee_pct)%)").tag(1)
                    }
                    .pickerStyle(.segmented)

                    if method == 0 {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Chọn mệnh giá chuyển khoản")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(presets, id: \.self) { amt in
                                        Button {
                                            bankAmount = amt
                                        } label: {
                                            Text(NexusTheme.vnd(amt))
                                                .font(.caption.monospaced().weight(.bold))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 9)
                                                .background(bankAmount == amt ? NexusTheme.primary : NexusTheme.bgDeep)
                                                .foregroundStyle(.white)
                                                .clipShape(Capsule())
                                        }
                                    }
                                }
                            }

                            if let qrUrl = store.vietQrUrl(amount: bankAmount) {
                                HStack {
                                    Spacer()
                                    AsyncImage(url: qrUrl) { img in
                                        img.resizable().scaledToFit()
                                    } placeholder: {
                                        ProgressView().frame(height: 210)
                                    }
                                    .frame(width: 220, height: 250)
                                    .padding(10)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    Spacer()
                                }
                            }

                            copyRow(label: "Ngân hàng", value: store.bankConfig.bank_name, copyable: false)
                            copyRow(label: "Số tài khoản", value: store.bankConfig.bank_account, copyable: true)
                            copyRow(label: "Chủ tài khoản", value: store.bankConfig.bank_owner, copyable: false)
                            copyRow(label: "Nội dung bắt buộc", value: store.depositMemo, copyable: true, highlight: NexusTheme.emerald)

                            Button {
                                guard store.currentUser != nil else {
                                    selectedTab = 4
                                    store.showToast("Vui lòng đăng nhập trước khi báo nạp!", isError: true)
                                    return
                                }
                                Task { await store.submitDeposit(method: "bank", amount: bankAmount) }
                            } label: {
                                Label("Tôi Đã Chuyển Khoản — Báo Chuông Chủ Shop", systemImage: "bell.badge.fill")
                                    .font(.subheadline.weight(.heavy))
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(NexusTheme.emerald)
                                    .foregroundStyle(Color.black)
                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            }
                        }
                        .gamingCard()
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            Picker("Nhà mạng", selection: $telco) {
                                ForEach(telcos, id: \.self) { t in Text(t).tag(t) }
                            }
                            .pickerStyle(.menu)

                            Picker("Mệnh giá thẻ", selection: $cardAmount) {
                                ForEach([10000, 20000, 50000, 100000, 200000, 500000], id: \.self) { a in
                                    Text(NexusTheme.vnd(a)).tag(a)
                                }
                            }
                            .pickerStyle(.menu)

                            TextField("Số Seri thẻ", text: $serial)
                                .font(.body.monospaced())
                                .padding(12)
                                .background(NexusTheme.bgDeep)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .foregroundStyle(.white)

                            TextField("Mã nạp thẻ (PIN)", text: $pin)
                                .font(.body.monospaced())
                                .padding(12)
                                .background(NexusTheme.bgDeep)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .foregroundStyle(.white)

                            Button {
                                guard store.currentUser != nil else {
                                    selectedTab = 4
                                    store.showToast("Vui lòng đăng nhập để nạp thẻ!", isError: true)
                                    return
                                }
                                Task {
                                    await store.submitDeposit(method: "card", amount: cardAmount, telco: telco, serial: serial, pin: pin)
                                    serial = ""
                                    pin = ""
                                }
                            } label: {
                                Label("Gửi Thẻ Lên Hệ Thống", systemImage: "paperplane.fill")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .background(NexusTheme.primary)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                        .gamingCard()
                    }

                    // Ledger
                    if !store.walletTransactions.isEmpty {
                        Text("Sổ Phụ Biến Động Số Dư")
                            .font(.headline)
                            .foregroundStyle(.white)
                        ForEach(store.walletTransactions) { tx in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tx.reason)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                    Text("\(tx.ref_code) · \(NexusTheme.timeAgo(tx.created_at))")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(NexusTheme.textMuted)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text((tx.delta >= 0 ? "+" : "") + NexusTheme.vnd(tx.delta))
                                        .font(.caption.monospaced().weight(.bold))
                                        .foregroundStyle(tx.delta >= 0 ? NexusTheme.emerald : NexusTheme.accent)
                                    Text("Dư: \(NexusTheme.vnd(tx.balance_after))")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(NexusTheme.textMuted)
                                }
                            }
                            .gamingCard()
                        }
                    }
                }
                .padding(16)
            }
            .background(NexusTheme.bg.ignoresSafeArea())
            .navigationTitle("Nạp Tiền Ví")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func copyRow(label: String, value: String, copyable: Bool, highlight: Color = .white) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(NexusTheme.textMuted)
            Spacer()
            Text(value)
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(highlight)
            if copyable {
                Button {
                    UIPasteboard.general.string = value
                    store.showToast("Đã sao chép: \(value)")
                } label: {
                    Text("Copy")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(NexusTheme.primary.opacity(0.28))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
            }
        }
    }
}

// MARK: - TAB 5: ACCOUNT, MY ORDERS, PROOF VIEWER & LIVE CHAT

private struct ProofPreviewItem: Identifiable {
    let id = UUID()
    let code: String
    let url: String
}

struct AccountAndOrdersView: View {
    @EnvironmentObject var store: NexusStoreModel

    @State private var isRegisterMode: Bool = false
    @State private var username: String = ""
    @State private var displayName: String = ""
    @State private var password: String = ""
    @State private var subTab: Int = 0 // 0 = Orders, 1 = Live Chat
    @State private var chatInput: String = ""
    @State private var proofItem: ProofPreviewItem? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let user = store.currentUser {
                        // Signed-in Profile Header
                        HStack(spacing: 12) {
                            ZStack {
                                Circle().fill(NexusTheme.primary.opacity(0.28)).frame(width: 50, height: 50)
                                Image(systemName: user.role == "admin" ? "crown.fill" : "person.fill")
                                    .foregroundStyle(user.role == "admin" ? NexusTheme.amber : NexusTheme.secondary)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(user.display_name)
                                        .font(.headline)
                                        .foregroundStyle(.white)
                                    if user.role == "admin" {
                                        PillTag(text: "Chủ Shop", color: NexusTheme.accent)
                                    }
                                }
                                Text("@\(user.username) · \(user.vip_tier)")
                                    .font(.caption)
                                    .foregroundStyle(NexusTheme.textMuted)
                            }
                            Spacer()
                            Button("Thoát") {
                                store.logout()
                            }
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(NexusTheme.accent.opacity(0.2))
                            .foregroundStyle(NexusTheme.accent)
                            .clipShape(Capsule())
                        }
                        .gamingCard()

                        Picker("Mục", selection: $subTab) {
                            Text("Đơn Hàng (\(store.myOrders.count))").tag(0)
                            Text("Chat Hỗ Trợ").tag(1)
                        }
                        .pickerStyle(.segmented)

                        if subTab == 0 {
                            if store.myOrders.isEmpty {
                                Text("Bạn chưa có đơn hàng nào. Hãy chọn Mua Robux hoặc Cày Thuê để bắt đầu!")
                                    .font(.footnote)
                                    .foregroundStyle(NexusTheme.textMuted)
                                    .gamingCard()
                            } else {
                                ForEach(store.myOrders) { ord in
                                    orderCard(ord)
                                }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(store.supportMessages) { m in
                                    HStack {
                                        if m.sender_role == "user" { Spacer() }
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(m.message)
                                                .font(.footnote)
                                                .foregroundStyle(.white)
                                            Text("\(m.sender_role == "admin" ? "Chủ Shop" : "Bạn") · \(NexusTheme.timeAgo(m.created_at))")
                                                .font(.caption2)
                                                .foregroundStyle(.white.opacity(0.65))
                                        }
                                        .padding(10)
                                        .background(m.sender_role == "user" ? NexusTheme.primary : NexusTheme.cardElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        if m.sender_role != "user" { Spacer() }
                                    }
                                }
                                HStack(spacing: 8) {
                                    TextField("Nhắn Chủ Shop (báo thẳng về iPhone Admin)...", text: $chatInput)
                                        .padding(11)
                                        .background(NexusTheme.bgDeep)
                                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                        .foregroundStyle(.white)
                                    Button {
                                        let msg = chatInput
                                        chatInput = ""
                                        Task { await store.sendSupport(text: msg) }
                                    } label: {
                                        Image(systemName: "paperplane.fill")
                                            .frame(width: 44, height: 44)
                                            .background(NexusTheme.primary)
                                            .foregroundStyle(.white)
                                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    }
                                }
                            }
                            .gamingCard()
                        }
                    } else {
                        // Auth Card
                        VStack(alignment: .leading, spacing: 14) {
                            Picker("Chế độ", selection: $isRegisterMode) {
                                Text("Đăng Nhập").tag(false)
                                Text("Tạo Tài Khoản").tag(true)
                            }
                            .pickerStyle(.segmented)

                            if store.totalRegisteredUsers == 0 {
                                Text("Gợi ý: Shop chưa có tài khoản nào — đăng ký ngay để nhận quyền Chủ Shop (Admin) và bật chuông báo đơn 24/7!")
                                    .font(.caption)
                                    .foregroundStyle(NexusTheme.emerald)
                            }

                            TextField("Tên tài khoản (không dấu)", text: $username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(12)
                                .background(NexusTheme.bgDeep)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .foregroundStyle(.white)

                            if isRegisterMode {
                                TextField("Tên hiển thị", text: $displayName)
                                    .padding(12)
                                    .background(NexusTheme.bgDeep)
                                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    .foregroundStyle(.white)
                            }

                            SecureField("Mật khẩu (>= 6 ký tự)", text: $password)
                                .padding(12)
                                .background(NexusTheme.bgDeep)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .foregroundStyle(.white)

                            Button {
                                Task {
                                    if isRegisterMode {
                                        await store.register(username: username, displayName: displayName, password: password)
                                    } else {
                                        await store.login(username: username, password: password)
                                    }
                                }
                            } label: {
                                Text(isRegisterMode ? "Đăng Ký & Vào Shop" : "Đăng Nhập Ngay")
                                    .font(.subheadline.weight(.heavy))
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(NexusTheme.primary)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            }
                        }
                        .gamingCard(glowing: true)
                    }
                }
                .padding(16)
            }
            .background(NexusTheme.bg.ignoresSafeArea())
            .navigationTitle(store.currentUser == nil ? "Tài Khoản NexusBlx" : "Đơn Hàng & Hỗ Trợ")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable {
                await store.refreshCustomerData()
            }
            .sheet(item: $proofItem) { item in
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 14) {
                            if let url = URL(string: item.url) {
                                AsyncImage(url: url) { img in
                                    img.resizable().scaledToFit()
                                } placeholder: {
                                    ProgressView().padding(40)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                        .padding()
                    }
                    .background(NexusTheme.bg.ignoresSafeArea())
                    .navigationTitle("Bằng Chứng #\(item.code)")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Đóng") { proofItem = nil }
                        }
                    }
                }
            }
        }
    }

    private func orderCard(_ ord: CustomerOrder) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("#\(ord.order_code)")
                    .font(.caption.monospaced().weight(.bold))
                    .foregroundStyle(NexusTheme.secondary)
                Spacer()
                statusPill(ord.status)
            }
            Text(ord.item_title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)

            if !ord.roblox_username.isEmpty {
                Text("Roblox: @\(ord.roblox_username)" + (ord.gross_robux > 0 ? " · Gamepass \(ord.gross_robux) R$" : ""))
                    .font(.caption.monospaced())
                    .foregroundStyle(NexusTheme.textMuted)
            }

            if !ord.delivered_secret.isEmpty {
                HStack {
                    Text(ord.delivered_secret)
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(NexusTheme.emerald)
                    Spacer()
                    Button("Copy") {
                        UIPasteboard.general.string = ord.delivered_secret
                        store.showToast("Đã sao chép Tài khoản / Key!")
                    }
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(NexusTheme.emerald)
                    .foregroundStyle(Color.black)
                    .clipShape(Capsule())
                }
                .padding(10)
                .background(NexusTheme.bgDeep)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !ord.admin_note.isEmpty {
                Text("Shop nhắn: \(ord.admin_note)")
                    .font(.caption)
                    .foregroundStyle(NexusTheme.amber)
            }

            HStack {
                Text(NexusTheme.vnd(ord.price_vnd))
                    .font(.subheadline.monospaced().weight(.bold))
                    .foregroundStyle(NexusTheme.emerald)
                Spacer()
                if !ord.proof_image_url.isEmpty {
                    Button {
                        proofItem = ProofPreviewItem(code: ord.order_code, url: ord.proof_image_url)
                    } label: {
                        Label("Ảnh Bằng Chứng", systemImage: "photo.fill")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(NexusTheme.emerald.opacity(0.22))
                            .foregroundStyle(NexusTheme.emerald)
                            .clipShape(Capsule())
                    }
                }
                if ord.status == "completed" && !ord.is_reviewed {
                    Button {
                        Task {
                            await store.submitReview(
                                orderId: ord.id,
                                rating: 5,
                                comment: "Shop uy tín, duyệt đơn cực nhanh từ App iPhone 5 sao!"
                            )
                        }
                    } label: {
                        Text("Đánh Giá 5★")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(NexusTheme.primary)
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .gamingCard()
    }

    private func statusPill(_ st: String) -> some View {
        switch st {
        case "processing":
            return PillTag(text: "Đang Cày — Không Vào Acc", color: .cyan)
        case "completed":
            return PillTag(text: "Hoàn Thành", color: NexusTheme.emerald)
        case "cancelled":
            return PillTag(text: "Đã Huỷ & Hoàn Ví", color: NexusTheme.accent)
        default:
            return PillTag(text: "Chờ Duyệt", color: NexusTheme.amber)
        }
    }
}
