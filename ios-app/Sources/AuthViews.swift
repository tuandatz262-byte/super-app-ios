import SwiftUI
import UIKit

/// Màn hình Đăng nhập / Tạo tài khoản bằng Gmail + @username + xác thực OTP 6 số gửi qua Gmail.
struct AuthFlowView: View {
    @ObservedObject private var session = AppSessionStore.shared
    @ObservedObject private var perms = PermissionsManager.shared

    @State private var isRegisterMode: Bool = false
    @State private var isOTPStep: Bool = false
    @State private var showPassword: Bool = false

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
            .onTapGesture {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }

            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    // Thanh trạng thái kết nối Hosting + nút cấu hình Server API
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(session.serverHealthLabel.contains("Online") ? Color.green : Color.orange)
                                .frame(width: 8, height: 8)
                            Text(session.serverHealthLabel)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.82))
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            withAnimation { showServerConfig.toggle() }
                        } label: {
                            Image(systemName: "server.rack")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.orange)
                                .frame(width: 34, height: 34)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Circle())
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)

                    // Logo & Tagline
                    VStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        gradient: Gradient(colors: [Color.orange, Color.pink]),
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 68, height: 68)
                                .shadow(color: Color.orange.opacity(0.42), radius: 16, x: 0, y: 6)
                            Image(systemName: "bolt.horizontal.circle.fill")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundColor(.white)
                        }

                        Text("SuperApp VN")
                            .font(.system(size: 30, weight: .heavy))
                            .foregroundColor(.white)

                        Text("Chat · CallKit · Gaming Voice · Bảng tin · TikTok")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.72))
                            .multilineTextAlignment(.center)
                    }

                    // Hộp cấu hình Hosting API (ẩn gọn khi không cần)
                    if showServerConfig {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Hosting API Endpoint (nexusaivn.site)")
                                .font(.caption.bold())
                                .foregroundColor(.orange)
                            TextField("https://nexusaivn.site/superapp-api", text: $session.apiBaseURL)
                                .font(.system(size: 14))
                                .textInputAutocapitalization(.never)
                                .disableAutocorrection(true)
                                .keyboardType(.URL)
                                .padding(11)
                                .background(Color.white.opacity(0.09))
                                .foregroundColor(.white)
                                .cornerRadius(10)
                            Button("Kiểm tra lại kết nối Hosting") {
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
                        Picker("Chế độ", selection: $isRegisterMode) {
                            Text("Đăng nhập").tag(false)
                            Text("Tạo tài khoản Gmail").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 20)
                    }

                    // Thẻ biểu mẫu chính với nhãn rõ ràng, không bao giờ cắt chữ tiếng Việt
                    VStack(spacing: 14) {
                        if isOTPStep {
                            otpVerificationCard
                        } else if isRegisterMode {
                            registerFormCard
                        } else {
                            loginFormCard
                        }

                        if !statusMessage.isEmpty {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                    .padding(.top, 2)
                                Text(statusMessage)
                                    .font(.system(size: 13))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundColor(isError ? Color(red: 1.0, green: 0.45, blue: 0.45) : .green)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background((isError ? Color.red : Color.green).opacity(0.14))
                            .cornerRadius(12)
                        }
                    }
                    .padding(18)
                    .background(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(Color.white.opacity(0.11), lineWidth: 1)
                    )
                    .cornerRadius(20)
                    .padding(.horizontal, 18)

                    // Nút trải nghiệm nhanh Local-First (gọn, không bị cắt mép)
                    VStack(spacing: 10) {
                        Button {
                            session.enterLocalGuestMode()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bolt.fill")
                                Text("Vào nhanh Local-First · TikTok · CallKit")
                                    .font(.system(size: 13, weight: .bold))
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundColor(.orange)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .background(Color.orange.opacity(0.12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(Color.orange.opacity(0.32), lineWidth: 1)
                            )
                            .cornerRadius(14)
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
                    .padding(.horizontal, 20)
                    .padding(.bottom, 34)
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
        VStack(spacing: 13) {
            labeledField(
                label: "Gmail hoặc @username",
                icon: "at",
                placeholder: "VD: tuandat@gmail.com hoặc @tuandat",
                text: $loginIdentifier,
                isSecure: false,
                isEmail: true
            )
            labeledField(
                label: "Mật khẩu",
                icon: "lock.fill",
                placeholder: "Nhập mật khẩu của bạn",
                text: $loginPassword,
                isSecure: true,
                isEmail: false
            )

            Button {
                performLogin()
            } label: {
                HStack(spacing: 8) {
                    if isLoading { ProgressView().tint(.white) }
                    Text("Đăng nhập SuperApp")
                        .font(.system(size: 16, weight: .bold))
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
            labeledField(
                label: "Tên hiển thị",
                icon: "person.fill",
                placeholder: "VD: Tuấn Đạt",
                text: $regDisplayName,
                isSecure: false,
                isEmail: false
            )

            VStack(alignment: .leading, spacing: 5) {
                labeledField(
                    label: "Username @ tìm bạn bè",
                    icon: "at",
                    placeholder: "VD: tuandat_vn",
                    text: $regUsername,
                    isSecure: false,
                    isEmail: true
                )
                let cleaned = regUsername.lowercased().replacingOccurrences(of: "@", with: "").filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
                if !cleaned.isEmpty {
                    Text("Link tìm bạn bè của bạn: @\(cleaned)")
                        .font(.caption2.bold())
                        .foregroundColor(.orange)
                        .padding(.leading, 4)
                }
            }

            labeledField(
                label: "Địa chỉ Gmail nhận OTP",
                icon: "envelope.fill",
                placeholder: "VD: tenban@gmail.com",
                text: $regEmail,
                isSecure: false,
                isEmail: true
            )

            labeledField(
                label: "Mật khẩu (tối thiểu 6 ký tự)",
                icon: "lock.shield.fill",
                placeholder: "Nhập mật khẩu bảo mật",
                text: $regPassword,
                isSecure: true,
                isEmail: false
            )

            Button {
                requestOTP()
            } label: {
                HStack(spacing: 8) {
                    if isLoading { ProgressView().tint(.white) }
                    Image(systemName: "paperplane.fill")
                    Text("Gửi mã OTP qua Gmail")
                        .font(.system(size: 16, weight: .bold))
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
                .font(.system(size: 38))
                .foregroundColor(.orange)

            Text("Nhập mã OTP 6 chữ số")
                .font(.title3.bold())
                .foregroundColor(.white)

            Text("Mã đã được gửi tới \(regEmail). Kiểm tra cả hộp thư Spam nếu chưa thấy.")
                .font(.caption)
                .foregroundColor(.white.opacity(0.78))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            ZStack {
                HStack(spacing: 8) {
                    let chars = Array(otpCode.prefix(6))
                    ForEach(0..<6, id: \.self) { idx in
                        Text(idx < chars.count ? String(chars[idx]) : "•")
                            .font(.system(size: 24, weight: .bold, design: .monospaced))
                            .foregroundColor(idx < chars.count ? .orange : .white.opacity(0.32))
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color.white.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(idx < chars.count ? Color.orange : Color.white.opacity(0.18), lineWidth: 1.5)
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
                        .font(.system(size: 16, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(otpCode.count == 6 ? Color.green : Color.gray.opacity(0.45))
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
                .foregroundColor(.white.opacity(0.75))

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

    private func labeledField(
        label: String,
        icon: String,
        placeholder: String,
        text: Binding<String>,
        isSecure: Bool,
        isEmail: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.76))
                .padding(.leading, 2)

            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.orange)
                    .frame(width: 20)

                ZStack(alignment: .leading) {
                    if text.wrappedValue.isEmpty {
                        Text(placeholder)
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.42))
                            .lineLimit(1)
                    }
                    if isSecure && !showPassword {
                        SecureField("", text: text)
                            .font(.system(size: 15))
                            .foregroundColor(.white)
                    } else {
                        TextField("", text: text)
                            .font(.system(size: 15))
                            .foregroundColor(.white)
                            .textInputAutocapitalization(isEmail ? .never : .words)
                            .disableAutocorrection(isEmail || isSecure)
                            .keyboardType(isEmail ? .emailAddress : .default)
                    }
                }

                if isSecure {
                    Button {
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.6))
                    }
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.08))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
            .cornerRadius(12)
        }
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
