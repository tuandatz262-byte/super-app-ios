import SwiftUI
import UIKit

/// Màn hình Đăng nhập / Tạo tài khoản tức thì bằng Số điện thoại + Tên + @username (KHÔNG OTP, ẩn hoàn toàn API endpoint).
struct AuthFlowView: View {
    @ObservedObject private var session = AppSessionStore.shared
    @ObservedObject private var perms = PermissionsManager.shared

    @State private var isRegisterMode: Bool = false
    @State private var showPassword: Bool = false

    // Form Đăng nhập
    @State private var loginIdentifier: String = ""
    @State private var loginPassword: String = ""

    // Form Đăng ký nhanh bằng SĐT + Họ tên + @username (không cần OTP)
    @State private var regDisplayName: String = ""
    @State private var regUsername: String = ""
    @State private var regPhone: String = ""
    @State private var regPassword: String = ""

    @State private var isLoading: Bool = false
    @State private var statusMessage: String = ""
    @State private var isError: Bool = false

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
                    // Trạng thái SuperApp Cloud (ẩn hoàn toàn địa chỉ máy chủ API)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(session.serverHealthLabel.contains("Sẵn sàng") ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(session.serverHealthLabel)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.84))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.07))
                    .cornerRadius(20)
                    .padding(.top, 12)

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

                        Text("Đồng bộ 100% iPhone & Android · Rust Core v2.9 Official")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.74))
                            .multilineTextAlignment(.center)
                    }

                    Picker("Chế độ", selection: $isRegisterMode) {
                        Text("Đăng nhập").tag(false)
                        Text("Tạo tài khoản nhanh").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 20)

                    // Thẻ biểu mẫu chính
                    VStack(spacing: 14) {
                        if isRegisterMode {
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

                    // Trải nghiệm nhanh Local-First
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
    }

    private var loginFormCard: some View {
        VStack(spacing: 13) {
            labeledField(
                label: "Số điện thoại hoặc @username",
                icon: "phone.fill",
                placeholder: "VD: 0912345678 hoặc @tuandat",
                text: $loginIdentifier,
                isSecure: false,
                keyboard: .default,
                noCaps: true
            )
            labeledField(
                label: "Mật khẩu",
                icon: "lock.fill",
                placeholder: "Nhập mật khẩu của bạn",
                text: $loginPassword,
                isSecure: true,
                keyboard: .default,
                noCaps: true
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
                label: "Họ và tên hiển thị",
                icon: "person.fill",
                placeholder: "VD: Tuấn Đạt",
                text: $regDisplayName,
                isSecure: false,
                keyboard: .default,
                noCaps: false
            )

            VStack(alignment: .leading, spacing: 5) {
                labeledField(
                    label: "Tên tài khoản @username (tìm bạn bè)",
                    icon: "at",
                    placeholder: "VD: tuandat_vn",
                    text: $regUsername,
                    isSecure: false,
                    keyboard: .asciiCapable,
                    noCaps: true
                )
                let cleaned = regUsername.lowercased().replacingOccurrences(of: "@", with: "").filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
                if !cleaned.isEmpty {
                    Text("ID kết bạn của bạn: @\(cleaned)")
                        .font(.caption2.bold())
                        .foregroundColor(.orange)
                        .padding(.leading, 4)
                }
            }

            labeledField(
                label: "Số điện thoại (không cần OTP)",
                icon: "phone.circle.fill",
                placeholder: "VD: 0912345678",
                text: $regPhone,
                isSecure: false,
                keyboard: .phonePad,
                noCaps: true
            )

            labeledField(
                label: "Mật khẩu (tối thiểu 6 ký tự)",
                icon: "lock.shield.fill",
                placeholder: "Nhập mật khẩu bảo mật",
                text: $regPassword,
                isSecure: true,
                keyboard: .default,
                noCaps: true
            )

            Button {
                performInstantRegister()
            } label: {
                HStack(spacing: 8) {
                    if isLoading { ProgressView().tint(.white) }
                    Image(systemName: "checkmark.seal.fill")
                    Text("Tạo tài khoản & Vào App ngay")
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

    private func labeledField(
        label: String,
        icon: String,
        placeholder: String,
        text: Binding<String>,
        isSecure: Bool,
        keyboard: UIKeyboardType,
        noCaps: Bool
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
                            .textInputAutocapitalization(noCaps ? .never : .words)
                            .disableAutocorrection(noCaps || isSecure)
                            .keyboardType(keyboard)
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

    private func performInstantRegister() {
        isLoading = true
        statusMessage = ""
        Task {
            do {
                try await session.registerInstant(
                    phone: regPhone,
                    username: regUsername,
                    displayName: regDisplayName,
                    password: regPassword
                )
                SoundEffectEngine.shared.playGamingModeActivated()
            } catch {
                isError = true
                statusMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}
