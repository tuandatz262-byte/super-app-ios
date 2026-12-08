import SwiftUI
import UIKit

/// Tab Cá nhân (Facebook + Telegram + Discord Profile) kết hợp Trung tâm Quyền iOS, Test CallKit & Lõi Rust.
struct SettingsAndCoreView: View {
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var session = AppSessionStore.shared
    @ObservedObject private var perms = PermissionsManager.shared
    @ObservedObject private var bgKeepAlive = BackgroundCallKeepAliveEngine.shared

    @State private var cacheNotice: String = ""
    @State private var profileNotice: String = ""
    @State private var showEditProfile = false
    @State private var showAvatarPicker = false
    @State private var showCoverPicker = false
    @State private var isUploadingImage = false
    @State private var telemetry = EngineTelemetry(
        engineVersion: "Rust Core v2.9.0 Official",
        dbSizeKb: 0,
        totalLocalMessages: 0,
        cacheFileCount: 0,
        cacheTotalBytes: 0,
        prefetchActive: false,
        gamingVoiceActive: false
    )

    private var user: UserProfile? { session.currentUser }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    // 1. Thẻ Trang cá nhân (Ảnh bìa + Ảnh đại diện + @username + Bio + Trạng thái)
                    profileHeaderCard
                        .padding(.horizontal, 14)

                    if !profileNotice.isEmpty {
                        Text(profileNotice)
                            .font(.caption.bold())
                            .foregroundColor(.green)
                            .padding(.horizontal, 16)
                    }

                    // 2. Cuộc gọi Thời Gian Thực 16kHz & Nhận cuộc gọi chạy nền (v2.9)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("CUỘC GỌI 16KHZ RÕ TO & CHẠY NỀN 24/7")
                            .font(.caption.bold())
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 4)

                        // Bật/Tắt nhận cuộc gọi khi đã thoát ra màn hình chính / khoá màn hình
                        HStack(spacing: 12) {
                            Image(systemName: "bell.badge.waveform.fill")
                                .font(.title3)
                                .foregroundColor(.orange)
                                .frame(width: 38, height: 38)
                                .background(Color.orange.opacity(0.16))
                                .cornerRadius(10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Nhận cuộc gọi khi thoát app / khoá máy")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.primary)
                                Text(bgKeepAlive.isEnabled
                                     ? "Đang bật chạy nền · Không cần mở app vẫn đổ chuông & hiện thông báo"
                                     : "Đang tắt · Chỉ nhận thông báo khi mở SuperApp")
                                    .font(.caption2)
                                    .foregroundColor(bgKeepAlive.isEnabled ? .green : .secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $bgKeepAlive.isEnabled)
                                .labelsHidden()
                                .tint(.green)
                        }
                        .padding(12)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(14)

                        Button {
                            profileNotice = "Đang hiện màn hình Cuộc Gọi Đến + Thông báo Banner iOS + Chuông rung..."
                            bridge.simulateIncomingSystemCall(callerName: "Minh Carry", video: true)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "phone.arrow.down.left.fill")
                                    .font(.title3)
                                    .foregroundColor(.green)
                                    .frame(width: 38, height: 38)
                                    .background(Color.green.opacity(0.16))
                                    .cornerRadius(10)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Test màn hình Cuộc Gọi Đến + Thông báo")
                                        .font(.subheadline.bold())
                                        .foregroundColor(.primary)
                                    Text("Hiện đủ nút Chấp nhận / Từ chối + Banner iOS + Test Share MH")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundColor(.secondary)
                            }
                            .padding(12)
                            .background(Color(.secondarySystemBackground))
                            .cornerRadius(14)
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: 12) {
                            Image(systemName: "waveform.and.mic")
                                .font(.title3)
                                .foregroundColor(.cyan)
                                .frame(width: 38, height: 38)
                                .background(Color.cyan.opacity(0.16))
                                .cornerRadius(10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Thoại Wideband 16kHz + AGC chống nhỏ tiếng")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.primary)
                                Text("Tách riêng luồng tiếng 135ms và hình ảnh · Hết chập chờn & hỗ trợ Share MH")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(14)
                    }
                    .padding(.horizontal, 14)

                    // 3. Trung tâm cấp quyền hệ thống iPhone
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("QUYỀN HỆ THỐNG IPHONE (\(perms.grantedCount)/5)")
                                .font(.caption.bold())
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("Cấp hết quyền") {
                                perms.requestAllSequentially()
                            }
                            .font(.caption.bold())
                            .foregroundColor(.orange)
                        }
                        .padding(.horizontal, 4)

                        VStack(spacing: 8) {
                            compactPermRow("Micro", state: perms.microphone)
                            compactPermRow("Camera", state: perms.camera)
                            compactPermRow("Thông báo", state: perms.notifications)
                            compactPermRow("Thư viện ảnh", state: perms.photos)
                            compactPermRow("Danh bạ", state: perms.contacts)
                        }
                        .padding(12)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(14)
                    }
                    .padding(.horizontal, 14)

                    // 4. Lõi Rust Core v2.9.0 (SQLite WAL · Bộ đệm LRU 50MB · Mã hoá E2E · Ẩn hoàn toàn API Endpoint)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("LÕI RUST CORE v2.9 OFFICIAL · HIỆU NĂNG & BẢO MẬT")
                            .font(.caption.bold())
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 4)

                        VStack(spacing: 12) {
                            HStack {
                                Label("Kết nối Cloud", systemImage: "checkmark.shield.fill")
                                    .font(.subheadline)
                                Spacer()
                                Text(session.serverHealthLabel)
                                    .font(.caption2.bold())
                                    .foregroundColor(.green)
                                    .lineLimit(1)
                            }

                            Divider()

                            HStack {
                                Label("Động cơ Rust", systemImage: "cpu.fill")
                                    .font(.subheadline)
                                Spacer()
                                Text(telemetry.engineVersion)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundColor(.orange)
                                    .lineLimit(1)
                            }

                            HStack {
                                Label("SQLite WAL (<1ms)", systemImage: "cylinder.split.1x2")
                                    .font(.subheadline)
                                Spacer()
                                Text("\(telemetry.dbSizeKb) KB · \(telemetry.totalLocalMessages) tin")
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundColor(.green)
                            }

                            HStack {
                                Label("Bộ đệm Video LRU", systemImage: "internaldrive.fill")
                                    .font(.subheadline)
                                Spacer()
                                Text("\(bridge.cacheFileCount) video · \(bridge.formattedCacheMB) / 50 MB")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.orange)
                            }

                            HStack(spacing: 8) {
                                Button {
                                    let sample = "SuperApp-VN-E2E-OK"
                                    let sealed = encryptLocalNote(plain: sample, key: "ios_key")
                                    let opened = decryptLocalNote(cipherHex: sealed, key: "ios_key")
                                    cacheNotice = (opened == sample)
                                        ? "✓ Két mã hoá Rust E2E hoạt động chuẩn (\(sealed.prefix(14))...)"
                                        : "Lỗi kiểm thử mã hoá Rust"
                                } label: {
                                    Label("Test Rust E2E", systemImage: "lock.shield.fill")
                                        .font(.caption.bold())
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(Color.green.opacity(0.16))
                                        .foregroundColor(.green)
                                        .cornerRadius(10)
                                }

                                Button(role: .destructive) {
                                    let freed = bridge.purgeVideoCache()
                                    let mb = Double(freed) / (1024.0 * 1024.0)
                                    cacheNotice = String(format: "Đã giải phóng %.2f MB bộ nhớ đệm Rust.", mb)
                                } label: {
                                    Label("Dọn Cache 50MB", systemImage: "trash")
                                        .font(.caption.bold())
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(Color.red.opacity(0.14))
                                        .foregroundColor(.red)
                                        .cornerRadius(10)
                                }
                            }

                            if !cacheNotice.isEmpty {
                                Text(cacheNotice).font(.caption).foregroundColor(.green)
                            }

                            Divider()

                            Picker("Giao diện", selection: $bridge.themeOption) {
                                ForEach(AppThemeOption.allCases, id: \.self) { opt in
                                    Text(opt.rawValue).tag(opt)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(14)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(16)
                    }
                    .padding(.horizontal, 14)

                    // 5. Nút Đăng nhập / Đăng xuất
                    Button {
                        session.logout()
                    } label: {
                        HStack {
                            Image(systemName: session.authToken.isEmpty ? "person.badge.key.fill" : "rectangle.portrait.and.arrow.right")
                            Text(session.authToken.isEmpty ? "Đăng nhập / Tạo tài khoản bằng SĐT" : "Đăng xuất tài khoản")
                                .font(.subheadline.bold())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(session.authToken.isEmpty ? Color.orange : Color.red.opacity(0.16))
                        .foregroundColor(session.authToken.isEmpty ? .white : .red)
                        .cornerRadius(14)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 28)
                }
                .padding(.top, 8)
            }
            .navigationTitle("Trang cá nhân")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showEditProfile = true
                    } label: {
                        Image(systemName: "pencil.circle.fill")
                            .foregroundColor(.orange)
                    }
                }
            }
            .onAppear {
                perms.refreshStatuses()
                bridge.refreshCacheStats()
                DispatchQueue.global(qos: .utility).async {
                    let latest = getEngineTelemetry()
                    DispatchQueue.main.async {
                        self.telemetry = latest
                    }
                }
                Task {
                    await session.checkHealth()
                    await session.refreshMe()
                }
            }
            .sheet(isPresented: $showEditProfile) {
                EditProfileSheet()
            }
            .sheet(isPresented: $showAvatarPicker) {
                ImagePickerSheet { img in
                    uploadImage(img, isAvatar: true)
                }
            }
            .sheet(isPresented: $showCoverPicker) {
                ImagePickerSheet { img in
                    uploadImage(img, isAvatar: false)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var profileHeaderCard: some View {
        VStack(spacing: 0) {
            // Ảnh bìa (Cover Banner)
            ZStack(alignment: .topTrailing) {
                Group {
                    if let urlStr = user?.coverUrl, let url = URL(string: urlStr), !urlStr.isEmpty {
                        AsyncImage(url: url) { phase in
                            if case .success(let image) = phase {
                                image.resizable().scaledToFill()
                            } else {
                                defaultCoverGradient
                            }
                        }
                    } else {
                        defaultCoverGradient
                    }
                }
                .frame(height: 122)
                .frame(maxWidth: .infinity)
                .clipped()

                Button {
                    showCoverPicker = true
                } label: {
                    Label("Đổi ảnh bìa", systemImage: "camera.fill")
                        .font(.caption2.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.55))
                        .foregroundColor(.white)
                        .cornerRadius(12)
                        .padding(10)
                }
            }

            // Ảnh đại diện & thông tin chi tiết
            VStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    Button {
                        showAvatarPicker = true
                    } label: {
                        UserAvatarView(
                            url: user?.avatarUrl ?? "",
                            name: user?.displayName ?? "SuperApp",
                            symbol: nil,
                            size: 86,
                            isOnline: true
                        )
                        .overlay(Circle().stroke(Color(.secondarySystemBackground), lineWidth: 4))
                    }
                    .buttonStyle(.plain)

                    Image(systemName: isUploadingImage ? "arrow.triangle.2.circlepath" : "camera.circle.fill")
                        .font(.system(size: 24))
                        .foregroundColor(.orange)
                        .background(Circle().fill(Color(.systemBackground)))
                }
                .offset(y: -44)
                .padding(.bottom, -38)

                Text(user?.displayName ?? "SuperApp Member")
                    .font(.title3.bold())

                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = "@\(user?.username ?? "user")"
                        profileNotice = "Đã sao chép @\(user?.username ?? "user") để gửi bạn bè!"
                    } label: {
                        Label("@\(user?.username ?? "local_player")", systemImage: "doc.on.doc")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.orange.opacity(0.16))
                            .foregroundColor(.orange)
                            .cornerRadius(10)
                    }

                    Text(user?.statusText ?? "Đang rảnh")
                        .font(.caption2.bold())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.16))
                        .foregroundColor(.green)
                        .cornerRadius(10)
                }

                Text(user?.bio ?? "Chào mừng đến với SuperApp VN 🚀")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)

                if let phone = user?.phone, !phone.isEmpty {
                    Text("📱 \(phone)")
                        .font(.caption2.bold())
                        .foregroundColor(.secondary)
                }

                Divider().padding(.top, 4)

                HStack {
                    statColumn(value: "\(user?.friendsCount ?? 0)", label: "Bạn bè")
                    Divider().frame(height: 26)
                    statColumn(value: "\(user?.groupsCount ?? 0)", label: "Nhóm")
                    Divider().frame(height: 26)
                    statColumn(value: "\(user?.postsCount ?? 0)", label: "Bài đăng")
                }
                .padding(.bottom, 12)
            }
            .padding(.horizontal, 12)
        }
        .background(Color(.secondarySystemBackground))
        .cornerRadius(20)
    }

    private var defaultCoverGradient: some View {
        LinearGradient(
            gradient: Gradient(colors: [
                Color(red: 0.96, green: 0.42, blue: 0.14),
                Color(red: 0.65, green: 0.16, blue: 0.48),
                Color(red: 0.12, green: 0.14, blue: 0.28)
            ]),
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func statColumn(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline.bold())
            Text(label).font(.caption2).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func compactPermRow(_ title: String, state: PermissionState) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Text(state.rawValue)
                .font(.caption2.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(state.color.opacity(0.18))
                .foregroundColor(state.color)
                .cornerRadius(6)
        }
    }

    private func uploadImage(_ img: UIImage, isAvatar: Bool) {
        isUploadingImage = true
        profileNotice = isAvatar ? "Đang tải ảnh đại diện lên SuperApp Cloud..." : "Đang tải ảnh bìa lên SuperApp Cloud..."
        Task {
            do {
                if isAvatar {
                    try await session.uploadAvatar(image: img)
                    profileNotice = "Đã cập nhật ảnh đại diện thành công!"
                } else {
                    try await session.uploadCover(image: img)
                    profileNotice = "Đã cập nhật ảnh bìa thành công!"
                }
                SoundEffectEngine.shared.playMessageSent()
            } catch {
                profileNotice = error.localizedDescription
            }
            isUploadingImage = false
        }
    }
}

private struct EditProfileSheet: View {
    @ObservedObject private var session = AppSessionStore.shared
    @Environment(\.presentationMode) private var presentationMode

    @State private var displayName = ""
    @State private var username = ""
    @State private var bio = ""
    @State private var statusText = "Đang rảnh"
    @State private var isSaving = false
    @State private var errorMsg = ""

    private let statusPresets = ["Đang rảnh", "Đang leo Rank 🎮", "Đang nghe nhạc 🎧", "Không làm phiền 🌙"]

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Thông tin hiển thị")) {
                    TextField("Tên hiển thị", text: $displayName)
                    TextField("Username @ (tìm bạn bè)", text: $username)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                    TextField("Tiểu sử (Bio)", text: $bio)
                }

                Section(header: Text("Trạng thái hoạt động (Discord / Zalo)")) {
                    Picker("Chọn nhanh", selection: $statusText) {
                        ForEach(statusPresets, id: \.self) { s in
                            Text(s).tag(s)
                        }
                    }
                    TextField("Hoặc nhập trạng thái riêng...", text: $statusText)
                }

                if !errorMsg.isEmpty {
                    Section {
                        Text(errorMsg).font(.caption).foregroundColor(.red)
                    }
                }
            }
            .navigationTitle("Sửa trang cá nhân")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Huỷ") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        save()
                    } label: {
                        if isSaving { ProgressView() } else { Text("Lưu").bold().foregroundColor(.orange) }
                    }
                    .disabled(isSaving)
                }
            }
            .onAppear {
                if let u = session.currentUser {
                    displayName = u.displayName
                    username = u.username
                    bio = u.bio
                    statusText = u.statusText
                }
            }
        }
    }

    private func save() {
        isSaving = true
        errorMsg = ""
        Task {
            do {
                try await session.updateProfile(
                    displayName: displayName,
                    username: username,
                    bio: bio,
                    statusText: statusText
                )
                SoundEffectEngine.shared.playMessageSent()
                presentationMode.wrappedValue.dismiss()
            } catch {
                errorMsg = error.localizedDescription
            }
            isSaving = false
        }
    }
}
