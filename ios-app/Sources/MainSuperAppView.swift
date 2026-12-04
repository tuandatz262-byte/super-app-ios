import SwiftUI

struct MainSuperAppView: View {
    @ObservedObject private var bridge = CoreBridge.shared
    @State private var selectedTab: Int = 0

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $selectedTab) {
                ChatHomeView()
                    .tabItem {
                        Label("SuperChat", systemImage: "message.fill")
                    }
                    .tag(0)

                ShortVideoFeedView(isTabActive: selectedTab == 1)
                    .tabItem {
                        Label("Video", systemImage: "play.rectangle.fill")
                    }
                    .tag(1)

                SettingsAndCoreView()
                    .tabItem {
                        Label("Lõi Rust", systemImage: "cpu.fill")
                    }
                    .tag(2)
            }
            .accentColor(.orange)

            // Thanh nổi Dynamic Call / Gaming Voice Mode luôn hiển thị xuyên suốt 3 Tab
            if bridge.isInCall {
                ActiveCallFloatingBar()
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: bridge.isInCall)
        .sheet(isPresented: $bridge.showCallDashboard) {
            CallDashboardSheet()
        }
    }
}

private struct ActiveCallFloatingBar: View {
    @ObservedObject private var bridge = CoreBridge.shared

    var body: some View {
        HStack(spacing: 10) {
            Button {
                bridge.showCallDashboard = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: bridge.isGamingMode ? "gamecontroller.fill" : "phone.fill")
                        .foregroundColor(bridge.isGamingMode ? .orange : .green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(bridge.activeCallTarget.isEmpty ? "Cuộc gọi đang bật" : bridge.activeCallTarget)
                            .font(.caption.bold())
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(bridge.isGamingMode
                             ? "Gaming Voice 20kbps · \(bridge.formattedCallDuration)"
                             : "\(bridge.callState) · \(bridge.formattedCallDuration)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.white.opacity(0.78))
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                bridge.toggleGamingModeAction()
            } label: {
                Text(bridge.isGamingMode ? "Game ON" : "Game Mode")
                    .font(.caption2.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(bridge.isGamingMode ? Color.orange : Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(8)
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
        .cornerRadius(16)
        .shadow(color: Color.black.opacity(0.35), radius: 12, x: 0, y: 6)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }
}

private struct CallDashboardSheet: View {
    @ObservedObject private var bridge = CoreBridge.shared

    var body: some View {
        ZStack {
            LinearGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.07, green: 0.07, blue: 0.08),
                    Color(red: 0.12, green: 0.10, blue: 0.09)
                ]),
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 26) {
                HStack {
                    Button {
                        bridge.showCallDashboard = false
                    } label: {
                        Label("Thu nhỏ", systemImage: "chevron.down")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.12))
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }
                    Spacer()
                    Text(bridge.isGamingMode ? "OPUS 20KBPS · DTX 0 LAG" : (bridge.isVideoCall ? "HD VIDEO CALL" : "HD VOICE"))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(bridge.isGamingMode ? Color.orange.opacity(0.24) : Color.green.opacity(0.22))
                        .foregroundColor(bridge.isGamingMode ? .orange : .green)
                        .cornerRadius(10)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)

                Spacer()

                // Avatar & Trạng thái kết nối
                VStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .stroke(bridge.isGamingMode ? Color.orange.opacity(0.45) : Color.green.opacity(0.4), lineWidth: 3)
                            .frame(width: 124, height: 124)
                        Circle()
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 104, height: 104)
                        Image(systemName: bridge.isGamingMode ? "gamecontroller.fill" : (bridge.isVideoCall ? "video.fill" : "waveform"))
                            .font(.system(size: 42))
                            .foregroundColor(bridge.isGamingMode ? .orange : .white)
                    }

                    Text(bridge.activeCallTarget.isEmpty ? "Squad Voice" : bridge.activeCallTarget)
                        .font(.title2.bold())
                        .foregroundColor(.white)

                    Text("\(bridge.callState) · \(bridge.formattedCallDuration)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundColor(.white.opacity(0.72))
                }

                // Bảng thông số mạng chống lag game
                HStack(spacing: 12) {
                    CallTelemetryTile(
                        title: "Băng thông",
                        value: bridge.isGamingMode ? "20 kbps" : (bridge.isVideoCall ? "1.2 Mbps" : "48 kbps"),
                        accent: bridge.isGamingMode ? .orange : .green
                    )
                    CallTelemetryTile(
                        title: "Độ trễ Audio",
                        value: bridge.isGamingMode ? "10 ms" : "20 ms",
                        accent: .green
                    )
                    CallTelemetryTile(
                        title: "Video nền",
                        value: bridge.prefetchPaused ? "ĐÃ TẠM DỪNG" : "Bình thường",
                        accent: .orange
                    )
                }
                .padding(.horizontal, 20)

                Spacer()

                // Hàng nút điều khiển chính
                HStack(spacing: 18) {
                    CallControlButton(
                        icon: bridge.isMicMuted ? "mic.slash.fill" : "mic.fill",
                        label: bridge.isMicMuted ? "Đang tắt mic" : "Micro",
                        active: bridge.isMicMuted,
                        activeColor: .white
                    ) {
                        bridge.toggleMicAction()
                    }

                    CallControlButton(
                        icon: "gamecontroller.fill",
                        label: bridge.isGamingMode ? "Tắt Game" : "Game Mode",
                        active: bridge.isGamingMode,
                        activeColor: .orange
                    ) {
                        bridge.toggleGamingModeAction()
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
                        icon: bridge.isSpeakerOn ? "speaker.wave.3.fill" : "speaker.fill",
                        label: "Loa ngoài",
                        active: bridge.isSpeakerOn,
                        activeColor: .green
                    ) {
                        bridge.toggleSpeakerAction()
                    }
                }

                Button {
                    bridge.hangUpCall()
                } label: {
                    HStack {
                        Image(systemName: "phone.down.fill")
                        Text("Kết thúc cuộc gọi")
                            .fontWeight(.bold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.red)
                    .foregroundColor(.white)
                    .cornerRadius(16)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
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
                .foregroundColor(.white.opacity(0.6))
            Text(value)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(accent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.06))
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
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 54, height: 54)
                    .background(active ? activeColor : Color.white.opacity(0.14))
                    .foregroundColor(active && activeColor == .white ? .black : .white)
                    .clipShape(Circle())
                Text(label)
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.8))
            }
        }
    }
}
