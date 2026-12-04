import SwiftUI

/// Màn hình Đăng nhập / Tạo tài khoản bằng Gmail + @username + xác thực OTP 6 số gửi qua Gmail.
struct AuthFlowView: View {
    @ObservedObject private var session = AppSessionStore.shared
    @ObservedObject private var perms = PermissionsManager.shared

    @State private var isRegisterMode: Bool = false
    @State private var isOTPStep: Bool = false

    // Form Đăng nhập
    @State private var loginIdentifier: String = ""
    @State private var loginPassword: String = ""

    // Form Đăng ký Gmail + @username
    @State private var regDisplayName: String = ""
    @State private var regUsername: String = ""
    @State private var regEmail: String = ""
    @State private var regPassword: String = ""
    @State private var otpCode: String = ""
    @State private var resendCountdown: Int = 0

    @State private var isLoading: Bool = false
    @State private var statusMessage: String = ""
    @State private var isError: Bool = false
    @State private var showServerConfig: Bool = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            LinearGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.05, green: 0.06, blue: 0.09),
                    Color(red: 0.10, green: 0.08, blue: 0.12),
                    Color(red: 0.14, green: 0.08, blue: 0.06)
                ]),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 22) {
                    // Header thương hiệu + nút cấu hình Server API
                    HStack {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(session.serverHealthLabel.contains("Online") ? Color.green : Color.orange)
                                .frame(width: 8, height: 8)
                            Text(session.serverHealthLabel)
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.75))
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            showServerConfig.toggle()
                        } label: {
                            Image(systemName: "server.rack")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.orange)
                                .padding(8)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Circle())
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                    // Logo & Tagline
                    VStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        gradient: Gradient(colors: [Color.orange, Color.pink]),
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 74, height: 74)
                                .shadow(color: Color.orange.opacity(0.45), radius: 18, x: 0, y: 8)
                            Image(systemName: "bolt.horizontal.circle.fill")
                                .font(.system(size: 38, weight: .bold))
                                .foregroundColor(.white)
                        }

                        Text("SuperApp VN")
                            .font(.largeTitle.bold())
                            .foregroundColor(.white)

                        Text("Chat · CallKit · Gaming Voice · Bảng tin · TikTok")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.7))
                    }

                    // Hộp cấu hình Hosting API (ẩn gọn khi không cần)
                    if showServerConfig {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Hosting API Endpoint (x10Hosting)")
                                .font(.caption.bold())
                                .foregroundColor(.orange)
                            TextField("https://nexusaivn.site/superapp-api", text: $session.apiBaseURL)
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                                .keyboardType(.URL)
                                .padding(10)
                                .background(Color.white.opacity(0.08))
                                .foregroundColor(.white)
                                .cornerRadius(10)
                            Button("Kiểm tra kết nối Hosting") {
                                Task { await session.checkHealth() }
                            }
                            .font(.caption.bold())
                            .foregroundColor(.green)
                        }
                        .padding(14)
                        .background(Color.white.opacity(0.06))
                        .cornerRadius(14)
                        .padding(.horizontal, 20)
                    }

                    if !isOTPStep {
                        // Chuyển đổi Đăng nhập / Tạo tài khoản Gmail
                        Picker("Chế độ", selection: $isRegisterMode) {
                            Text("Đăng nhập").tag(false)
                            Text("Tạo tài khoản Gmail").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 20)
                    }

                    // Thẻ biểu mẫu chính
                    VStack(spacing: 14) {
                        if isOTPStep {
                            otpVerificationCard
                        } else if isRegisterMode {
                            registerFormCard
                        } else {
                            loginFormCard
                        }

                        if !statusMessage.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                Text(statusMessage)
                                    .font(.caption)
                            }
                            .foregroundColor(isError ? .red : .green)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background((isError ? Color.red : Color.green).opacity(0.14))
                            .cornerRadius(10)
                        }
                    }
                    .padding(20)
                    .background(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    )
                    .cornerRadius(22)
                    .padding(.horizontal, 20)

                    // Nút trải nghiệm nhanh Local-First (dùng ngay cả khi chưa cấu hình SMTP hosting)
                    VStack(spacing: 10) {
                        Button {
                            session.enterLocalGuestMode()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bolt.fill")
                                Text("Vào nhanh chế độ Local-First + TikTok + CallKit")
                                    .font(.subheadline.bold())
                            }
                            .foregroundColor(.orange)
                            .padding(.vertical, 10)
                        }

                        if !perms.allGranted {
                            Button {
                                perms.shouldShowOnboarding = true
                            } label: {
                                Label("Cấp đủ quyền iPhone (\(perms.grantedCount)/5)", systemImage: "shield.lefthalf.filled")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.75))
                            }
                        }
                    }
                    .padding(.bottom, 32)
                }
            }
        }
        .onAppear {
            Task { await session.checkHealth() }
        }
        .onReceive(timer) { _ in
            if resendCountdown > 0 {
                resendCountdown -= 1
            }
        }
    }

    private var loginFormCard: some View {
        VStack(spacing: 12) {
            authField(icon: "at", placeholder: "Gmail hoặc @username", text: $loginIdentifier, isSecure: false, isEmail: true)
            authField(icon: "lock.fill", placeholder: "Mật khẩu", text: $loginPassword, isSecure: true, isEmail: false)

            Button {
                performLogin()
            } label: {
                HStack {
                    if isLoading { ProgressView().tint(.white) }
                    Text("Đăng nhập SuperApp")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.orange)
                .foregroundColor(.white)
                .cornerRadius(14)
            }
            .disabled(isLoading)
            .padding(.top, 4)
        }
    }

    private var registerFormCard: some View {
        VStack(spacing: 12) {
            authField(icon: "person.fill", placeholder: "Tên hiển thị (VD: Tuấn Đạt)", text: $regDisplayName, isSecure: false, isEmail: false)

            VStack(alignment: .leading, spacing: 4) {
                authField(icon: "at", placeholder: "Username tìm bạn (VD: tuandat_vn)", text: $regUsername, isSecure: false, isEmail: true)
                let cleaned = regUsername.lowercased().replacingOccurrences(of: "@", with: "").filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
                if !cleaned.isEmpty {
                    Text("Bạn bè sẽ tìm thấy bạn bằng: @\(cleaned)")
                        .font(.caption2)
                        .foregroundColor(.orange)
                        .padding(.leading, 4)
                }
            }

            authField(icon: "envelope.fill", placeholder: "Địa chỉ Gmail nhận mã OTP", text: $regEmail, isSecure: false, isEmail: true)
            authField(icon: "lock.shield.fill", placeholder: "Mật khẩu (tối thiểu 6 ký tự)", text: $regPassword, isSecure: true, isEmail: false)

            Button {
                requestOTP()
            } label: {
                HStack(spacing: 8) {
                    if isLoading { ProgressView().tint(.white) }
                    Image(systemName: "paperplane.fill")
                    Text("Gửi mã OTP qua Gmail")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    LinearGradient(gradient: Gradient(colors: [Color.orange, Color.pink]), startPoint: .leading, endPoint: .trailing)
                )
                .foregroundColor(.white)
                .cornerRadius(14)
            }
            .disabled(isLoading)
            .padding(.top, 4)
        }
    }

    private var otpVerificationCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "envelope.badge.shield.half.filled")
                .font(.system(size: 40))
                .foregroundColor(.orange)

            Text("Nhập mã OTP từ Gmail")
                .font(.title3.bold())
                .foregroundColor(.white)

            Text("Mã gồm 6 chữ số đã được gửi tới **\(regEmail)**. Kiểm tra cả hộp thư Spam nếu chưa thấy.")
                .font(.caption)
                .foregroundColor(.white.opacity(0.75))
                .multilineTextAlignment(.center)

            // 6 ô hiển thị mã OTP sắc nét
            ZStack {
                HStack(spacing: 8) {
                    let chars = Array(otpCode.prefix(6))
                    ForEach(0..<6, id: \.self) { idx in
                        Text(idx < chars.count ? String(chars[idx]) : "•")
                            .font(.system(size: 24, weight: .bold, design: .monospaced))
                            .foregroundColor(idx < chars.count ? .orange : .white.opacity(0.3))
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color.white.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(idx < chars.count ? Color.orange : Color.white.opacity(0.16), lineWidth: 1.5)
                            )
                            .cornerRadius(12)
                    }
                }

                TextField("", text: $otpCode)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .foregroundColor(.clear)
                    .accentColor(.clear)
                    .frame(height: 52)
                    .onChange(of: otpCode) { newVal in
                        let digits = newVal.filter(\.isNumber)
                        if digits.count > 6 {
                            otpCode = String(digits.prefix(6))
                        } else if digits != newVal {
                            otpCode = digits
                        }
                    }
            }

            Button {
                verifyOTP()
            } label: {
                HStack {
                    if isLoading { ProgressView().tint(.white) }
                    Text("Xác thực & Tạo tài khoản")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(otpCode.count == 6 ? Color.green : Color.gray.opacity(0.5))
                .foregroundColor(.white)
                .cornerRadius(14)
            }
            .disabled(isLoading || otpCode.count != 6)

            HStack {
                Button("Sửa thông tin") {
                    isOTPStep = false
                    otpCode = ""
                    statusMessage = ""
                }
                .font(.caption)
                .foregroundColor(.white.opacity(0.7))

                Spacer()

                Button(resendCountdown > 0 ? "Gửi lại sau \(resendCountdown)s" : "Gửi lại mã OTP") {
                    requestOTP()
                }
                .font(.caption.bold())
                .foregroundColor(resendCountdown > 0 ? .gray : .orange)
                .disabled(resendCountdown > 0 || isLoading)
            }
        }
    }

    private func authField(icon: String, placeholder: String, text: Binding<String>, isSecure: Bool, isEmail: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundColor(.orange)
                .frame(width: 20)
            if isSecure {
                SecureField(placeholder, text: text)
                    .foregroundColor(.white)
            } else {
                TextField(placeholder, text: text)
                    .foregroundColor(.white)
                    .textInputAutocapitalization(isEmail ? .never : .words)
                    .disableAutocorrection(isEmail)
                    .keyboardType(isEmail ? .emailAddress : .default)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(Color.white.opacity(0.08))
        .cornerRadius(13)
    }

    private func performLogin() {
        isLoading = true
        statusMessage = ""
        Task {
            do {
                try await session.login(identifier: loginIdentifier, password: loginPassword)
                SoundEffectEngine.shared.playCallConnected()
            } catch {
                isError = true
                statusMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func requestOTP() {
        isLoading = true
        statusMessage = ""
        let cleanUser = regUsername.lowercased().replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let msg = try await session.requestRegisterOTP(
                    email: regEmail,
                    username: cleanUser,
                    displayName: regDisplayName,
                    password: regPassword
                )
                isError = false
                statusMessage = msg
                isOTPStep = true
                resendCountdown = 60
                SoundEffectEngine.shared.playMessageSent()
            } catch {
                isError = true
                statusMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func verifyOTP() {
        isLoading = true
        statusMessage = ""
        Task {
            do {
                try await session.verifyRegisterOTP(email: regEmail, otp: otpCode)
                SoundEffectEngine.shared.playGamingModeActivated()
            } catch {
                isError = true
                statusMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}
