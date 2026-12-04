import SwiftUI
import AVFoundation
import Photos
import Contacts
import UserNotifications
import UIKit

enum PermissionState: String {
    case granted = "Đã cấp"
    case denied = "Bị từ chối"
    case notDetermined = "Chưa cấp"

    var color: Color {
        switch self {
        case .granted: return .green
        case .denied: return .red
        case .notDetermined: return .orange
        }
    }
}

/// Quản lý & tự động yêu cầu toàn bộ quyền iOS cần thiết ngay khi vào SuperApp.
final class PermissionsManager: ObservableObject {
    static let shared = PermissionsManager()

    @Published var microphone: PermissionState = .notDetermined
    @Published var camera: PermissionState = .notDetermined
    @Published var notifications: PermissionState = .notDetermined
    @Published var photos: PermissionState = .notDetermined
    @Published var contacts: PermissionState = .notDetermined
    @Published var isRequestingAll: Bool = false
    @Published var shouldShowOnboarding: Bool = false

    private let onboardingSeenKey = "superapp_permissions_onboarded_v2"

    var allGranted: Bool {
        microphone == .granted &&
        camera == .granted &&
        notifications == .granted &&
        photos == .granted &&
        contacts == .granted
    }

    var grantedCount: Int {
        [microphone, camera, notifications, photos, contacts].filter { $0 == .granted }.count
    }

    private init() {
        refreshStatuses()
        if !UserDefaults.standard.bool(forKey: onboardingSeenKey) {
            shouldShowOnboarding = true
        }
    }

    func refreshStatuses() {
        // Microphone
        let micStatus: PermissionState
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted: micStatus = .granted
        case .denied: micStatus = .denied
        default: micStatus = .notDetermined
        }

        // Camera
        let camStatus: PermissionState
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: camStatus = .granted
        case .denied, .restricted: camStatus = .denied
        default: camStatus = .notDetermined
        }

        // Photos
        let photoStatus: PermissionState
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited: photoStatus = .granted
        case .denied, .restricted: photoStatus = .denied
        default: photoStatus = .notDetermined
        }

        // Contacts
        let contactStatus: PermissionState
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: contactStatus = .granted
        case .denied, .restricted: contactStatus = .denied
        default: contactStatus = .notDetermined
        }

        DispatchQueue.main.async {
            self.microphone = micStatus
            self.camera = camStatus
            self.photos = photoStatus
            self.contacts = contactStatus
        }

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let notifStatus: PermissionState
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: notifStatus = .granted
            case .denied: notifStatus = .denied
            default: notifStatus = .notDetermined
            }
            DispatchQueue.main.async {
                self.notifications = notifStatus
            }
        }
    }

    /// Tự động bật lần lượt các hộp thoại cấp quyền hệ thống iOS.
    func requestAllSequentially(completion: (() -> Void)? = nil) {
        guard !isRequestingAll else { return }
        DispatchQueue.main.async { self.isRequestingAll = true }

        Task {
            // 1. Micro
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                AVAudioSession.sharedInstance().requestRecordPermission { _ in
                    cont.resume()
                }
            }
            refreshStatuses()

            // 2. Camera
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                AVCaptureDevice.requestAccess(for: .video) { _ in
                    cont.resume()
                }
            }
            refreshStatuses()

            // 3. Thông báo
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            refreshStatuses()

            // 4. Thư viện ảnh
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            refreshStatuses()

            // 5. Danh bạ
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                CNContactStore().requestAccess(for: .contacts) { _, _ in
                    cont.resume()
                }
            }
            refreshStatuses()

            await MainActor.run {
                self.isRequestingAll = false
                UserDefaults.standard.set(true, forKey: self.onboardingSeenKey)
                completion?()
            }
        }
    }

    func markOnboardingSeen() {
        UserDefaults.standard.set(true, forKey: onboardingSeenKey)
        shouldShowOnboarding = false
    }

    func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

/// Màn hình yêu cầu cấp đủ quyền ngay khi lần đầu mở app.
struct PermissionOnboardingView: View {
    @ObservedObject private var perms = PermissionsManager.shared
    @State private var didAutoPrompt = false

    var body: some View {
        ZStack {
            LinearGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.05, green: 0.06, blue: 0.09),
                    Color(red: 0.11, green: 0.08, blue: 0.07)
                ]),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color.orange.opacity(0.18))
                            .frame(width: 78, height: 78)
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundColor(.orange)
                    }
                    Text("Cấp quyền cho SuperApp VN")
                        .font(.title2.bold())
                        .foregroundColor(.white)
                    Text("Để gọi điện CallKit, Video Call HD, gửi ảnh đại diện và tìm bạn bè hoạt động mượt nhất, hãy cho phép đủ 5 quyền bên dưới.")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }
                .padding(.top, 20)

                VStack(spacing: 10) {
                    PermissionRowCard(icon: "mic.fill", title: "Micro (CallKit & Gaming Voice)", detail: "Gọi thoại thật + đo sóng giọng nói 10ms", state: perms.microphone)
                    PermissionRowCard(icon: "video.fill", title: "Camera (Video Call HD)", detail: "Gọi video trực tiếp & chụp ảnh đại diện", state: perms.camera)
                    PermissionRowCard(icon: "bell.badge.fill", title: "Thông báo (Cuộc gọi & Tin nhắn)", detail: "Nhận cuộc gọi đến, tin nhắn, lời mời kết bạn", state: perms.notifications)
                    PermissionRowCard(icon: "photo.on.rectangle.angled", title: "Thư viện ảnh", detail: "Đổi ảnh đại diện, ảnh bìa, gửi ảnh nhóm chat", state: perms.photos)
                    PermissionRowCard(icon: "person.crop.circle.badge.checkmark", title: "Danh bạ", detail: "Gợi ý bạn bè & hiển thị tên trên CallKit", state: perms.contacts)
                }
                .padding(.horizontal, 16)

                Spacer()

                VStack(spacing: 10) {
                    Button {
                        perms.requestAllSequentially {
                            if perms.allGranted {
                                perms.markOnboardingSeen()
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if perms.isRequestingAll {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "checkmark.shield.fill")
                            }
                            Text(perms.allGranted ? "Đã cấp đủ 5/5 quyền · Vào App" : "Cấp toàn bộ quyền ngay (\(perms.grantedCount)/5)")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(perms.allGranted ? Color.green : Color.orange)
                        .foregroundColor(.white)
                        .cornerRadius(16)
                    }

                    HStack(spacing: 14) {
                        Button("Mở Cài đặt iPhone") {
                            perms.openSystemSettings()
                        }
                        .font(.caption.bold())
                        .foregroundColor(.orange)

                        Text("·").foregroundColor(.white.opacity(0.35))

                        Button("Tiếp tục vào App") {
                            perms.markOnboardingSeen()
                        }
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.75))
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 26)
            }
        }
        .onAppear {
            perms.refreshStatuses()
            // Tự động bật hộp thoại cấp quyền hệ thống ngay khi vào app lần đầu
            if !didAutoPrompt && !perms.allGranted {
                didAutoPrompt = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                    perms.requestAllSequentially()
                }
            }
        }
    }
}

struct PermissionRowCard: View {
    let icon: String
    let title: String
    let detail: String
    let state: PermissionState

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.orange)
                .frame(width: 36, height: 36)
                .background(Color.orange.opacity(0.15))
                .cornerRadius(10)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                Text(detail)
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.65))
            }

            Spacer()

            Text(state.rawValue)
                .font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(state.color.opacity(0.2))
                .foregroundColor(state.color)
                .cornerRadius(8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.06))
        .cornerRadius(14)
    }
}
