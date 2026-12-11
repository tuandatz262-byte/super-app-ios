import PhotosUI
import SwiftUI
import UIKit

/// Dedicated Shop Owner Mobile Command & 24/7 Real-Time Order Alert Tab:
/// - Toggle 24/7 Background Order Chime & test live order notifications
/// - Decrypt & 1-tap copy customer Roblox Username / Password / 2FA Backup Code
/// - Pick completion proof screenshot from iPhone Photos and complete orders in 1 tap
/// - Approve / Reject VietQR & Scratch-Card deposits, manage Robux stock & Vault items
struct AdminCenterView: View {
    @EnvironmentObject var store: NexusStoreModel
    @ObservedObject private var alertEngine = OrderAlertEngine.shared

    @State private var section: Int = 0 // 0=Orders, 1=Deposits, 2=Store/Vault, 3=Chat
    @State private var orderNotes: [Int: String] = [:]
    @State private var proofPickerItem: PhotosPickerItem? = nil
    @State private var activeOrderIdForProof: Int? = nil

    @State private var selectedVaultProductId: Int = 0
    @State private var vaultBulkLines: String = ""
    @State private var tierRates: [Int: String] = [:]
    @State private var tierStocks: [Int: String] = [:]
    @State private var supportReplies: [Int: String] = [:]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. 24/7 Real-Time iPhone Order Alert Control Box
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Trực Chuông Báo Đơn 24/7", systemImage: "bell.and.waves.left.and.right.fill")
                                .font(.headline)
                                .foregroundStyle(.white)
                            Spacer()
                            PillTag(
                                text: alertEngine.keepAlive24x7Enabled ? "ĐANG TRỰC NỀN" : "TẠM TẮT",
                                color: alertEngine.keepAlive24x7Enabled ? NexusTheme.emerald : NexusTheme.amber
                            )
                        }

                        Toggle(isOn: $alertEngine.keepAlive24x7Enabled) {
                            Text("Đổ chuông + Đẩy thông báo ngay cả khi thoát App / Khoá màn hình")
                                .font(.caption)
                                .foregroundStyle(NexusTheme.textMuted)
                        }
                        .tint(NexusTheme.emerald)

                        Button {
                            Task { await store.triggerTestOrderAlert() }
                        } label: {
                            Label("Phát Thử Chuông Báo Đơn Hàng Mới Ngay", systemImage: "speaker.wave.3.fill")
                                .font(.caption.weight(.heavy))
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(NexusTheme.accent)
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }

                        if !alertEngine.recentAlerts.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Thông báo vừa nổ gần nhất:")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(NexusTheme.secondary)
                                ForEach(alertEngine.recentAlerts.prefix(3)) { ev in
                                    Text("• \(ev.title): \(ev.body)")
                                        .font(.caption2)
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(NexusTheme.bgDeep)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                    .gamingCard(glowing: true)

                    // 2. KPI Summary Grid
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        kpiBox(title: "Doanh Thu Xong", value: NexusTheme.vnd(store.adminStats.revenue_completed), color: NexusTheme.emerald)
                        kpiBox(title: "Đơn Chờ / Đang Cày", value: "\(store.adminStats.pending_orders)", color: NexusTheme.amber)
                        kpiBox(title: "Nạp Chờ Duyệt", value: "\(store.adminStats.pending_deposits)", color: NexusTheme.accent)
                        kpiBox(title: "Thành Viên", value: "\(store.adminStats.total_users)", color: NexusTheme.secondary)
                    }

                    Picker("Quản trị", selection: $section) {
                        Text("Đơn (\(store.adminStats.pending_orders))").tag(0)
                        Text("Nạp (\(store.adminStats.pending_deposits))").tag(1)
                        Text("Kho & Giá").tag(2)
                        Text("Chat").tag(3)
                    }
                    .pickerStyle(.segmented)

                    if section == 0 {
                        ordersSection
                    } else if section == 1 {
                        depositsSection
                    } else if section == 2 {
                        catalogAndVaultSection
                    } else {
                        supportSection
                    }
                }
                .padding(16)
            }
            .background(NexusTheme.bg.ignoresSafeArea())
            .navigationTitle("Trung Tâm Chủ Shop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await store.loadAdminDashboard() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .refreshable {
                await store.loadAdminDashboard()
            }
            .onChange(of: proofPickerItem) { newItem in
                guard let item = newItem, let oid = activeOrderIdForProof else { return }
                Task {
                    if let rawData = try? await item.loadTransferable(type: Data.self),
                       let uiImg = UIImage(data: rawData),
                       let compressed = uiImg.jpegData(compressionQuality: 0.76) {
                        let note = orderNotes[oid] ?? "Đã hoàn thành đơn kèm ảnh bằng chứng — Hãy đổi mật khẩu ngay!"
                        await store.adminUpdateOrder(orderId: oid, status: "completed", note: note, proofJpegData: compressed)
                    }
                    proofPickerItem = nil
                }
            }
        }
    }

    // MARK: - Subsections

    private var ordersSection: some View {
        VStack(spacing: 12) {
            if store.adminOrders.isEmpty {
                Text("Chưa có đơn hàng nào.").font(.footnote).foregroundStyle(NexusTheme.textMuted).gamingCard()
            }
            ForEach(store.adminOrders) { ord in
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("#\(ord.order_code) · @\(ord.username)")
                            .font(.caption.monospaced().weight(.bold))
                            .foregroundStyle(NexusTheme.secondary)
                        Spacer()
                        Text(NexusTheme.vnd(ord.price_vnd))
                            .font(.caption.monospaced().weight(.heavy))
                            .foregroundStyle(NexusTheme.emerald)
                    }

                    Text(ord.item_title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)

                    if !ord.roblox_username.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            credRow(label: "User", val: ord.roblox_username, color: .white)
                            if !ord.roblox_password.isEmpty {
                                credRow(label: "Pass", val: ord.roblox_password, color: NexusTheme.amber)
                            }
                            if !ord.backup_code_2fa.isEmpty {
                                credRow(label: "2FA", val: ord.backup_code_2fa, color: NexusTheme.emerald)
                            }
                            if ord.gross_robux > 0 {
                                Text("Gamepass cần mua: \(ord.gross_robux) R$ (Thực nhận \(ord.robux_net) R$)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(NexusTheme.amber)
                            }
                        }
                        .padding(10)
                        .background(NexusTheme.bgDeep)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if !ord.customer_note.isEmpty {
                        Text("Ghi chú khách: \(ord.customer_note)")
                            .font(.caption)
                            .foregroundStyle(NexusTheme.textMuted)
                    }

                    if ord.status != "cancelled" {
                        TextField(
                            "Ghi chú trả khách...",
                            text: Binding(
                                get: { orderNotes[ord.id] ?? ord.admin_note },
                                set: { orderNotes[ord.id] = $0 }
                            )
                        )
                        .font(.caption)
                        .padding(9)
                        .background(NexusTheme.bgDeep)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .foregroundStyle(.white)

                        HStack(spacing: 8) {
                            Button {
                                Task {
                                    await store.adminUpdateOrder(
                                        orderId: ord.id,
                                        status: "processing",
                                        note: orderNotes[ord.id] ?? "Shop đang vào acc cày — Tuyệt đối không vào game!"
                                    )
                                }
                            } label: {
                                Text("Nhận Cày")
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(NexusTheme.primary)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }

                            PhotosPicker(selection: $proofPickerItem, matching: .images) {
                                Label("Up Ảnh & Xong", systemImage: "photo.badge.checkmark")
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(NexusTheme.emerald)
                                    .foregroundStyle(Color.black)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .simultaneousGesture(TapGesture().onEnded {
                                activeOrderIdForProof = ord.id
                            })
                        }

                        HStack(spacing: 8) {
                            Button {
                                Task {
                                    await store.adminUpdateOrder(
                                        orderId: ord.id,
                                        status: "completed",
                                        note: orderNotes[ord.id] ?? "Đơn đã hoàn thành 100%!"
                                    )
                                }
                            } label: {
                                Text("Đánh Dấu Hoàn Thành")
                                    .font(.caption2.weight(.bold))
                                    .frame(maxWidth: .infinity, minHeight: 34)
                                    .background(NexusTheme.emerald.opacity(0.22))
                                    .foregroundStyle(NexusTheme.emerald)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }

                            if ord.status != "completed" {
                                Button {
                                    Task {
                                        await store.adminUpdateOrder(
                                            orderId: ord.id,
                                            status: "cancelled",
                                            note: orderNotes[ord.id] ?? "Đã huỷ đơn & hoàn 100% tiền về ví"
                                        )
                                    }
                                } label: {
                                    Text("Huỷ & Hoàn Ví")
                                        .font(.caption2.weight(.bold))
                                        .frame(maxWidth: .infinity, minHeight: 34)
                                        .background(NexusTheme.accent.opacity(0.22))
                                        .foregroundStyle(NexusTheme.accent)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                        }
                    } else {
                        PillTag(text: "Đã Huỷ & Hoàn Tiền 100%", color: NexusTheme.accent)
                    }
                }
                .gamingCard()
            }
        }
    }

    private var depositsSection: some View {
        VStack(spacing: 10) {
            if store.adminDeposits.isEmpty {
                Text("Chưa có lệnh nạp tiền nào.").font(.footnote).foregroundStyle(NexusTheme.textMuted).gamingCard()
            }
            ForEach(store.adminDeposits) { dep in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("#\(dep.deposit_code) · @\(dep.username)")
                            .font(.caption.monospaced().weight(.bold))
                            .foregroundStyle(.white)
                        Spacer()
                        PillTag(text: dep.method == "bank" ? "VietQR" : dep.card_telco, color: NexusTheme.secondary)
                    }
                    Text("Mệnh giá: \(NexusTheme.vnd(dep.amount)) → Thực cộng: \(NexusTheme.vnd(dep.net_amount))")
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(NexusTheme.emerald)

                    if dep.method == "card" {
                        credRow(label: "Seri", val: dep.card_serial, color: .white)
                        credRow(label: "PIN", val: dep.card_pin, color: NexusTheme.amber)
                    } else {
                        Text("Nội dung CK: \(dep.sender_note)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(NexusTheme.textMuted)
                    }

                    if dep.status == "pending" {
                        HStack(spacing: 10) {
                            Button {
                                Task { await store.adminDecideDeposit(depositId: dep.id, action: "approve") }
                            } label: {
                                Text("Duyệt +Cộng Tiền")
                                    .font(.caption.weight(.heavy))
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .background(NexusTheme.emerald)
                                    .foregroundStyle(Color.black)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            Button {
                                Task { await store.adminDecideDeposit(depositId: dep.id, action: "reject") }
                            } label: {
                                Text("Từ Chối")
                                    .font(.caption.weight(.bold))
                                    .frame(width: 96, minHeight: 40)
                                    .background(NexusTheme.accent.opacity(0.22))
                                    .foregroundStyle(NexusTheme.accent)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    } else {
                        PillTag(
                            text: dep.status.uppercased(),
                            color: dep.status == "approved" ? NexusTheme.emerald : NexusTheme.accent
                        )
                    }
                }
                .gamingCard()
            }
        }
    }

    private var catalogAndVaultSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Chỉnh Nhanh Tỷ Giá & Kho Robux")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                ForEach(store.robuxTiers) { tier in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tier.title).font(.caption.weight(.bold)).foregroundStyle(NexusTheme.secondary)
                        HStack(spacing: 8) {
                            TextField(
                                "Tỷ giá",
                                text: Binding(
                                    get: { tierRates[tier.id] ?? "\(tier.rate_per_1000)" },
                                    set: { tierRates[tier.id] = $0 }
                                )
                            )
                            .keyboardType(.numberPad)
                            .font(.caption.monospaced())
                            .padding(8)
                            .background(NexusTheme.bgDeep)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .foregroundStyle(.white)

                            TextField(
                                "Kho R$",
                                text: Binding(
                                    get: { tierStocks[tier.id] ?? "\(tier.stock_robux)" },
                                    set: { tierStocks[tier.id] = $0 }
                                )
                            )
                            .keyboardType(.numberPad)
                            .font(.caption.monospaced())
                            .padding(8)
                            .background(NexusTheme.bgDeep)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .foregroundStyle(.white)

                            Button("Lưu") {
                                let r = Int(tierRates[tier.id] ?? "\(tier.rate_per_1000)") ?? tier.rate_per_1000
                                let s = Int(tierStocks[tier.id] ?? "\(tier.stock_robux)") ?? tier.stock_robux
                                Task { await store.adminSaveRobuxTier(id: tier.id, rate: r, stock: s) }
                            }
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(NexusTheme.primary)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
            .gamingCard()

            VStack(alignment: .leading, spacing: 10) {
                Text("Nạp Lô Acc / Key Vào Kho Giao Tự Động 1s")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)

                let vaultProds = store.adminProducts.filter { $0.kind == "vault" && $0.is_active }
                Picker("Sản phẩm kho", selection: $selectedVaultProductId) {
                    ForEach(vaultProds) { vp in
                        Text("\(vp.title) (Còn \(vp.stock_available))").tag(vp.id)
                    }
                }
                .pickerStyle(.menu)
                .onAppear {
                    if selectedVaultProductId == 0, let first = vaultProds.first {
                        selectedVaultProductId = first.id
                    }
                }

                TextEditor(text: $vaultBulkLines)
                    .font(.caption.monospaced())
                    .frame(height: 100)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(NexusTheme.bgDeep)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .foregroundStyle(.white)

                Button {
                    let pid = selectedVaultProductId != 0 ? selectedVaultProductId : (vaultProds.first?.id ?? 0)
                    guard pid > 0, !vaultBulkLines.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    let lines = vaultBulkLines
                    vaultBulkLines = ""
                    Task { await store.adminImportVault(productId: pid, lines: lines) }
                } label: {
                    Label("Mã Hoá AES-256 & Nạp Kho", systemImage: "lock.shield.fill")
                        .font(.caption.weight(.heavy))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(NexusTheme.emerald)
                        .foregroundStyle(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
            .gamingCard()
        }
    }

    private var supportSection: some View {
        VStack(spacing: 12) {
            if store.adminSupportThreads.isEmpty {
                Text("Chưa có hội thoại hỗ trợ nào.").font(.footnote).foregroundStyle(NexusTheme.textMuted).gamingCard()
            }
            ForEach(store.adminSupportThreads) { th in
                VStack(alignment: .leading, spacing: 8) {
                    Text("Khách hàng: @\(th.username)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(NexusTheme.secondary)
                    ForEach(th.messages.suffix(5)) { m in
                        Text("\(m.sender_role == "admin" ? "Shop" : "Khách"): \(m.message)")
                            .font(.caption)
                            .foregroundStyle(m.sender_role == "admin" ? NexusTheme.emerald : .white)
                    }
                    HStack(spacing: 8) {
                        TextField(
                            "Trả lời khách...",
                            text: Binding(
                                get: { supportReplies[th.user_id] ?? "" },
                                set: { supportReplies[th.user_id] = $0 }
                            )
                        )
                        .font(.caption)
                        .padding(9)
                        .background(NexusTheme.bgDeep)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .foregroundStyle(.white)

                        Button("Gửi") {
                            let msg = supportReplies[th.user_id] ?? ""
                            supportReplies[th.user_id] = ""
                            Task { await store.adminReplySupport(userId: th.user_id, message: msg) }
                        }
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(NexusTheme.primary)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
                .gamingCard()
            }
        }
    }

    private func kpiBox(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.subheadline.monospaced().weight(.heavy))
                .foregroundStyle(color)
            Text(title)
                .font(.caption2)
                .foregroundStyle(NexusTheme.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .gamingCard()
    }

    private func credRow(label: String, val: String, color: Color) -> some View {
        HStack {
            Text("\(label):")
                .font(.caption2)
                .foregroundStyle(NexusTheme.textMuted)
            Text(val)
                .font(.caption.monospaced().weight(.bold))
                .foregroundStyle(color)
            Spacer()
            Button("Copy") {
                UIPasteboard.general.string = val
                store.showToast("Đã sao chép \(label)!")
            }
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(NexusTheme.primary.opacity(0.28))
            .foregroundStyle(.white)
            .clipShape(Capsule())
        }
    }
}
