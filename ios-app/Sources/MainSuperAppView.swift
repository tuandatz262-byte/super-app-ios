import SwiftUI

struct MainSuperAppView: View {
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var session = AppSessionStore.shared
    @State private var selectedTab: Int = 0

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $selectedTab) {
                ChatHomeView()
                    .tabItem {
                        Label("Chat", systemImage: "message.fill")
                    }
                    .tag(0)

                SocialFeedView()
                    .tabItem {
                        Label("Bảng tin", systemImage: "sparkles.rectangle.stack.fill")
                    }
                    .tag(1)

                ShortVideoFeedView(isTabActive: selectedTab == 2)
                    .tabItem {
                        Label("TikTok", systemImage: "play.rectangle.fill")
                    }
                    .tag(2)

                FriendsAndSearchView()
                    .tabItem {
                        Label("Bạn bè", systemImage: "person.2.fill")
                    }
                    .badge(session.incomingRequests.count)
                    .tag(3)

                SettingsAndCoreView()
                    .tabItem {
                        Label("Cá nhân", systemImage: "person.crop.circle.fill")
                    }
                    .tag(4)
            }
            .accentColor(.orange)

            // Thanh nổi cuộc gọi thời gian thực / Chia sẻ Màn hình xuyên suốt 5 Tab
            if bridge.isInCall {
                ActiveCallFloatingBar()
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
            }

            // Thông báo trạng thái cuộc gọi (Từ chối / Nhỡ / Chưa đăng nhập...)
            if !bridge.callStatusBanner.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "phone.badge.waveform.fill")
                        .foregroundColor(.orange)
                    Text(bridge.callStatusBanner)
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.9))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.orange.opacity(0.45), lineWidth: 1)
                )
                .cornerRadius(14)
                .shadow(color: .black.opacity(0.4), radius: 10, x: 0, y: 4)
                .padding(.horizontal, 16)
                .padding(.top, bridge.isInCall ? 68 : 10)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(90)
            }

            // Màn hình Cuộc Gọi Đến toàn màn hình (100% hiện nút Chấp nhận & Từ chối — không phụ thuộc CallKit)
            if let incoming = bridge.pendingIncomingCall {
                IncomingCallOverlayView(signal: incoming)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(100)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: bridge.isInCall)
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: bridge.pendingIncomingCall?.callId)
        .animation(.easeInOut(duration: 0.22), value: bridge.callStatusBanner)
        .onChange(of: selectedTab) { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        .fullScreenCover(isPresented: $bridge.showCallDashboard) {
            CallDashboardSheet()
        }
        .onAppear {
            Task { await session.syncAllAfterLogin() }
        }
    }
}

// MARK: - Màn Hình Cuộc Gọi Đến Toàn Màn Hình (Chấp nhận / Từ chối rõ ràng)

private struct IncomingCallOverlayView: View {
    let signal: IncomingCallSignal
    @ObservedObject private var bridge = CoreBridge.shared
    @State private var pulse = false

    private var callTypeLabel: String {
        if signal.isGamingMode { return "GAMING VOICE SQUAD" }
        return signal.isVideo ? "CUỘC GỌI VIDEO HD ĐẾN" : "CUỘC GỌI THOẠI ĐẾN"
    }

    var body: some View {
        ZStack {
            LinearGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.04, green: 0.06, blue: 0.09),
                    Color(red: 0.07, green: 0.12, blue: 0.13),
                    Color(red: 0.05, green: 0.06, blue: 0.09)
                ]),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                // Nhãn loại cuộc gọi phía trên
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 9, height: 9)
                        .scaleEffect(pulse ? 1.35 : 0.85)
                    Text(callTypeLabel)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(.green)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.green.opacity(0.16))
                .cornerRadius(20)
                .padding(.top, 52)

                Spacer()

                // Avatar + Vòng sóng rung đổ chuông
                ZStack {
                    Circle()
                        .stroke(Color.green.opacity(0.24), lineWidth: 2)
                        .frame(width: pulse ? 196 : 138, height: pulse ? 196 : 138)
                        .opacity(pulse ? 0.0 : 0.85)

                    Circle()
                        .stroke(Color.orange.opacity(0.32), lineWidth: 2.5)
                        .frame(width: pulse ? 164 : 124, height: pulse ? 164 : 124)
                        .opacity(pulse ? 0.15 : 0.9)

                    UserAvatarView(
                        url: signal.callerAvatar,
                        name: signal.callerName,
                        symbol: nil,
                        size: 112,
                        isOnline: true
                    )
                    .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 6)
                }

                VStack(spacing: 8) {
                    Text(signal.callerName)
                        .font(.system(size: 28, weight: .heavy))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    Text("@\(signal.callerUsername)\(signal.chatName.isEmpty ? "" : " · \(signal.chatName)")")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.white.opacity(0.72))

                    Text("Đang đổ chuông · Chạm Chấp nhận để nghe gọi & chia sẻ màn hình")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.58))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                        .padding(.top, 4)
                }

                Spacer()

                // 2 nút Từ chối (Đỏ) & Chấp nhận (Xanh) cỡ lớn dễ bấm
                HStack(spacing: 68) {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        bridge.declinePendingIncomingCall()
                    } label: {
                        VStack(spacing: 10) {
                            Image(systemName: "phone.down.fill")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 74, height: 74)
                                .background(Color.red)
                                .clipShape(Circle())
                                .shadow(color: Color.red.opacity(0.45), radius: 14, x: 0, y: 6)
                            Text("Từ chối")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                        }
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                        bridge.acceptPendingIncomingCall()
                    } label: {
                        VStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(Color.green.opacity(0.28))
                                    .frame(width: pulse ? 92 : 76, height: pulse ? 92 : 76)
                                Image(systemName: signal.isVideo ? "video.fill" : "phone.fill")
                                    .font(.system(size: 28, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 74, height: 74)
                                    .background(Color.green)
                                    .clipShape(Circle())
                                    .shadow(color: Color.green.opacity(0.5), radius: 14, x: 0, y: 6)
                            }
                            Text("Chấp nhận")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                        }
                    }
                }
                .padding(.bottom, 54)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.25).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
    }
}

// MARK: - Thanh Nổi Cuộc Gọi Đang Hoạt Động (Hỗ trợ thu nhỏ khi đang Share Màn Hình)

private struct ActiveCallFloatingBar: View {
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var media = RealTimeCallMediaEngine.shared

    private var subtitleText: String {
        if !bridge.isCallConnected {
            return "Đang đổ chuông... Chờ bắt máy"
        }
        if media.isScreenSharing {
            return "🖥 Đang chia sẻ màn hình · \(bridge.formattedCallDuration)"
        }
        if media.remoteFrameKind == "screen" {
            return "🖥 Đang xem màn hình · \(bridge.formattedCallDuration)"
        }
        return bridge.isGamingMode
            ? "Gaming Voice · \(bridge.formattedCallDuration)"
            : "Đã kết nối · \(bridge.formattedCallDuration)"
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                bridge.showCallDashboard = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: media.isScreenSharing
                          ? "rectangle.inset.filled.and.person.filled"
                          : (bridge.isGamingMode ? "gamecontroller.fill" : (bridge.isVideoCall ? "video.fill" : "phone.fill")))
                        .foregroundColor(media.isScreenSharing ? .cyan : (bridge.isCallConnected ? .green : .orange))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(bridge.activeCallTarget.isEmpty ? "Cuộc gọi SuperApp" : bridge.activeCallTarget)
                            .font(.caption.bold())
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(subtitleText)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.white.opacity(0.82))
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            if media.isScreenSharing {
                Button {
                    bridge.toggleScreenShareAction()
                } label: {
                    Text("Dừng Share")
                        .font(.caption2.bold())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Color.cyan)
                        .foregroundColor(.black)
                        .cornerRadius(8)
                }
            } else {
                Button {
                    bridge.showCallDashboard = true
                } label: {
                    Text("Mở gọi")
                        .font(.caption2.bold())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(bridge.isCallConnected ? Color.green : Color.orange)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
            }

            Button {
                bridge.hangUpCall()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.caption.bold())
                    .padding(8)
                    .background(Color.red)
                    .foregroundColor(.white)
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.92))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(media.isScreenSharing ? Color.cyan.opacity(0.55) : Color.white.opacity(0.12), lineWidth: 1)
        )
        .cornerRadius(16)
        .shadow(color: Color.black.opacity(0.38), radius: 12, x: 0, y: 6)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }
}

// MARK: - Màn Hình Đàm Thoại Thời Gian Thực + Xem Camera & Share Màn Hình

private struct CallDashboardSheet: View {
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var media = RealTimeCallMediaEngine.shared
    @State private var ringPulse = false

    private var hasRemoteVisual: Bool {
        media.remoteFrameImage != nil
    }

    private var localCameraActive: Bool {
        bridge.isVideoCall && !bridge.isGamingMode
    }

    private var badgeText: String {
        if !bridge.isCallConnected { return "ĐANG ĐỔ CHUÔNG..." }
        if media.isScreenSharing { return "🖥 ĐANG CHIA SẺ MÀN HÌNH" }
        if media.remoteFrameKind == "screen" { return "🖥 ĐANG XEM MÀN HÌNH" }
        if bridge.isGamingMode { return "GAMING VOICE · LIVE" }
        return bridge.isVideoCall ? "VIDEO LIVE · \(bridge.formattedCallDuration)" : "THOẠI LIVE · \(bridge.formattedCallDuration)"
    }

    private var badgeColor: Color {
        if !bridge.isCallConnected { return .orange }
        if media.isScreenSharing || media.remoteFrameKind == "screen" { return .cyan }
        return .green
    }

    var body: some View {
        ZStack {
            // LỚP NỀN: Luồng Màn hình / Camera của đối phương HOẶC Camera của mình HOẶC nền Obsidian
            if let remoteImg = media.remoteFrameImage {
                Color.black.ignoresSafeArea()
                if media.remoteFrameKind == "screen" {
                    Image(uiImage: remoteImg)
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .scaledToFit()
                        .ignoresSafeArea()
                } else {
                    Image(uiImage: remoteImg)
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .scaledToFill()
                        .ignoresSafeArea()
                }
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color.black.opacity(0.55),
                        Color.clear,
                        Color.clear,
                        Color.black.opacity(0.82)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            } else if localCameraActive {
                CameraPreviewView(isFrontCamera: bridge.isFrontCamera) { jpeg in
                    RealTimeCallMediaEngine.shared.pushLocalCameraFrame(jpeg)
                }
                .ignoresSafeArea()
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color.black.opacity(0.58),
                        Color.clear,
                        Color.black.opacity(0.86)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            } else {
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color(red: 0.05, green: 0.06, blue: 0.09),
                        Color(red: 0.12, green: 0.08, blue: 0.07)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }

            // KHUNG CAMERA NHỎ (PiP) góc phải khi đang xem Màn hình / Camera đối phương
            if hasRemoteVisual && localCameraActive {
                VStack {
                    HStack {
                        Spacer()
                        CameraPreviewView(isFrontCamera: bridge.isFrontCamera) { jpeg in
                            RealTimeCallMediaEngine.shared.pushLocalCameraFrame(jpeg)
                        }
                        .frame(width: 102, height: 146)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.white.opacity(0.45), lineWidth: 1.5)
                        )
                        .shadow(color: .black.opacity(0.55), radius: 10, x: 0, y: 4)
                        .padding(.trailing, 16)
                        .padding(.top, 76)
                    }
                    Spacer()
                }
            }

            // GIAO DIỆN ĐIỀU KHIỂN CHÍNH
            VStack(spacing: 16) {
                // Header: Thu nhỏ + Trạng thái thật + Đổi Camera
                HStack(spacing: 8) {
                    Button {
                        bridge.showCallDashboard = false
                    } label: {
                        Label("Thu nhỏ", systemImage: "chevron.down")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.52))
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }

                    Spacer()

                    Text(badgeText)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(badgeColor.opacity(0.24))
                        .foregroundColor(badgeColor)
                        .cornerRadius(10)
                        .lineLimit(1)

                    if localCameraActive {
                        Button {
                            bridge.flipCameraAction()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                                .font(.system(size: 16, weight: .bold))
                                .padding(8)
                                .background(Color.black.opacity(0.52))
                                .foregroundColor(.white)
                                .clipShape(Circle())
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)

                // Biểu ngữ khi đang xem màn hình đối phương hoặc đang chia sẻ màn hình của mình
                if media.remoteFrameKind == "screen" {
                    HStack(spacing: 6) {
                        Image(systemName: "display")
                        Text("Đang xem màn hình của \(bridge.activeCallTarget)")
                            .font(.caption.bold())
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.cyan.opacity(0.22))
                    .foregroundColor(.cyan)
                    .cornerRadius(12)
                } else if media.isScreenSharing {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle.fill")
                            .foregroundColor(.red)
                        Text("Đang chia sẻ màn hình · Bấm Thu nhỏ để thao tác ứng dụng")
                            .font(.caption.bold())
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.cyan.opacity(0.26))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.cyan.opacity(0.6), lineWidth: 1))
                    .cornerRadius(12)
                    .padding(.horizontal, 16)
                }

                if !media.screenShareError.isEmpty {
                    Text(media.screenShareError)
                        .font(.caption2.bold())
                        .foregroundColor(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }

                Spacer()

                // Avatar + Sóng giọng nói Micro thật (ẩn gọn khi đang xem màn hình/video đối phương)
                if !hasRemoteVisual {
                    VStack(spacing: 14) {
                        if !localCameraActive {
                            ZStack {
                                if !bridge.isCallConnected {
                                    Circle()
                                        .stroke(Color.orange.opacity(0.35), lineWidth: 3)
                                        .frame(width: ringPulse ? 168 : 118, height: ringPulse ? 168 : 118)
                                        .opacity(ringPulse ? 0.0 : 0.9)
                                } else {
                                    Circle()
                                        .stroke(
                                            (bridge.isGamingMode ? Color.orange : Color.green).opacity(0.38),
                                            lineWidth: 3
                                        )
                                        .frame(
                                            width: 116 + (bridge.isMicMuted ? 0 : media.liveMicLevel * 58),
                                            height: 116 + (bridge.isMicMuted ? 0 : media.liveMicLevel * 58)
                                        )
                                        .animation(.easeOut(duration: 0.08), value: media.liveMicLevel)
                                }

                                UserAvatarView(
                                    url: bridge.activeCallAvatar,
                                    name: bridge.activeCallTarget.isEmpty ? "SuperApp" : bridge.activeCallTarget,
                                    symbol: bridge.isGamingMode ? "gamecontroller.fill" : nil,
                                    size: 104,
                                    isOnline: bridge.isCallConnected
                                )
                            }
                        }

                        Text(bridge.activeCallTarget.isEmpty ? "Cuộc gọi SuperApp" : bridge.activeCallTarget)
                            .font(.title2.bold())
                            .foregroundColor(.white)
                            .shadow(radius: 4)

                        if bridge.isCallConnected {
                            Text("\(bridge.callState) · \(bridge.formattedCallDuration)")
                                .font(.subheadline.monospacedDigit().bold())
                                .foregroundColor(.green)
                        } else {
                            VStack(spacing: 4) {
                                Text("Đang đổ chuông...")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.orange)
                                Text("Chờ người nhận bấm Chấp nhận (không gọi ảo)")
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.72))
                            }
                        }
                    }

                    // Thông số kết nối thực tế
                    HStack(spacing: 10) {
                        CallTelemetryTile(
                            title: "Trạng thái",
                            value: bridge.isCallConnected ? "THỜI GIAN THẬT" : "ĐANG CHỜ MÁY",
                            accent: bridge.isCallConnected ? .green : .orange
                        )
                        CallTelemetryTile(
                            title: "Âm thanh",
                            value: bridge.isCallConnected ? "HD 16kHz · AGC" : "Chuông chờ",
                            accent: .green
                        )
                        CallTelemetryTile(
                            title: "Chia sẻ MH",
                            value: media.isScreenSharing ? "ĐANG PHÁT" : (media.remoteFrameKind == "screen" ? "ĐANG XEM" : "Sẵn sàng"),
                            accent: media.isScreenSharing || media.remoteFrameKind == "screen" ? .cyan : .orange
                        )
                    }
                    .padding(.horizontal, 18)
                } else {
                    // Khi đang xem màn hình/video đối phương -> hiển thị tên + giờ gọn phía dưới
                    HStack(spacing: 8) {
                        Circle().fill(Color.green).frame(width: 8, height: 8)
                        Text(bridge.activeCallTarget)
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        Text("· \(bridge.formattedCallDuration)")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.white.opacity(0.8))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.55))
                    .cornerRadius(14)
                }

                Spacer().frame(height: 6)

                // Hàng 5 nút điều khiển (Micro · Camera · Share MH · Loa · Game Mode)
                HStack(spacing: 12) {
                    CallControlButton(
                        icon: bridge.isMicMuted ? "mic.slash.fill" : "mic.fill",
                        label: bridge.isMicMuted ? "Tắt Mic" : "Micro",
                        active: bridge.isMicMuted,
                        activeColor: .white
                    ) {
                        bridge.toggleMicAction()
                    }

                    CallControlButton(
                        icon: bridge.isVideoCall ? "video.fill" : "video.slash.fill",
                        label: "Camera",
                        active: bridge.isVideoCall,
                        activeColor: .blue
                    ) {
                        bridge.toggleCameraAction()
                    }

                    CallControlButton(
                        icon: media.isScreenSharing ? "stop.circle.fill" : "rectangle.inset.filled.and.person.filled",
                        label: media.isScreenSharing ? "Dừng MH" : "Share MH",
                        active: media.isScreenSharing,
                        activeColor: .cyan
                    ) {
                        bridge.toggleScreenShareAction()
                    }
                    .opacity(bridge.isCallConnected ? 1.0 : 0.48)

                    CallControlButton(
                        icon: bridge.isSpeakerOn ? "speaker.wave.3.fill" : "speaker.fill",
                        label: "Loa ngoài",
                        active: bridge.isSpeakerOn,
                        activeColor: .green
                    ) {
                        bridge.toggleSpeakerAction()
                    }

                    CallControlButton(
                        icon: "gamecontroller.fill",
                        label: bridge.isGamingMode ? "Game ON" : "Game",
                        active: bridge.isGamingMode,
                        activeColor: .orange
                    ) {
                        bridge.toggleGamingModeAction()
                    }
                }
                .padding(.horizontal, 10)

                // Nút Huỷ / Kết thúc cuộc gọi
                Button {
                    bridge.hangUpCall()
                } label: {
                    HStack {
                        Image(systemName: "phone.down.fill")
                        Text(bridge.isCallConnected ? "Kết thúc cuộc gọi" : "Huỷ cuộc gọi")
                            .fontWeight(.bold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.red)
                    .foregroundColor(.white)
                    .cornerRadius(16)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: false)) {
                ringPulse = true
            }
        }
    }
}

private struct CallTelemetryTile: View {
    let title: String
    let value: String
    let accent: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.white.opacity(0.68))
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .background(Color.black.opacity(0.42))
        .cornerRadius(12)
    }
}

private struct CallControlButton: View {
    let icon: String
    let label: String
    let active: Bool
    let activeColor: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 52, height: 52)
                    .background(active ? activeColor : Color.black.opacity(0.48))
                    .foregroundColor(active && (activeColor == .white || activeColor == .cyan) ? .black : .white)
                    .clipShape(Circle())
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))
                    .lineLimit(1)
            }
        }
    }
}
