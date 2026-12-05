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

            // Thanh nổi Dynamic CallKit / Gaming Voice Mode xuyên suốt 5 Tab
            if bridge.isInCall {
                ActiveCallFloatingBar()
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: bridge.isInCall)
        .onChange(of: selectedTab) { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        .sheet(isPresented: $bridge.showCallDashboard) {
            CallDashboardSheet()
        }
        .onAppear {
            Task { await session.syncAllAfterLogin() }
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
                    Image(systemName: bridge.isGamingMode ? "gamecontroller.fill" : (bridge.isVideoCall ? "video.fill" : "phone.fill"))
                        .foregroundColor(bridge.isGamingMode ? .orange : .green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(bridge.activeCallTarget.isEmpty ? "Cuộc gọi CallKit" : bridge.activeCallTarget)
                            .font(.caption.bold())
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(bridge.isGamingMode
                             ? "CallKit Gaming 20kbps · \(bridge.formattedCallDuration)"
                             : "CallKit \(bridge.callState) · \(bridge.formattedCallDuration)")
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
        .shadow(color: Color.black.opacity(0.38), radius: 12, x: 0, y: 6)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }
}

private struct CallDashboardSheet: View {
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var micMonitor = CoreBridge.shared.micMonitor

    var body: some View {
        ZStack {
            // Nền Camera thật khi gọi Video Call HD, hoặc nền Obsidian khi gọi Thoại / Gaming Voice
            if bridge.isVideoCall && !bridge.isGamingMode {
                CameraPreviewView(isFrontCamera: bridge.isFrontCamera)
                    .ignoresSafeArea()
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color.black.opacity(0.55),
                        Color.clear,
                        Color.black.opacity(0.85)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            } else {
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color(red: 0.06, green: 0.07, blue: 0.10),
                        Color(red: 0.13, green: 0.09, blue: 0.08)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }

            VStack(spacing: 22) {
                HStack {
                    Button {
                        bridge.showCallDashboard = false
                    } label: {
                        Label("Thu nhỏ", systemImage: "chevron.down")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.45))
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }

                    Spacer()

                    Text(bridge.isGamingMode ? "CALLKIT · OPUS 20KBPS" : (bridge.isVideoCall ? "CALLKIT · HD VIDEO" : "CALLKIT · HD VOICE"))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(bridge.isGamingMode ? Color.orange.opacity(0.28) : Color.green.opacity(0.26))
                        .foregroundColor(bridge.isGamingMode ? .orange : .green)
                        .cornerRadius(10)

                    if bridge.isVideoCall && !bridge.isGamingMode {
                        Button {
                            bridge.flipCameraAction()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                                .font(.system(size: 16, weight: .bold))
                                .padding(8)
                                .background(Color.black.opacity(0.45))
                                .foregroundColor(.white)
                                .clipShape(Circle())
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)

                Spacer()

                // Avatar + Sóng giọng nói thật theo Micro iPhone (khi không bật Video toàn màn hình)
                VStack(spacing: 14) {
                    if !bridge.isVideoCall || bridge.isGamingMode {
                        ZStack {
                            // Vòng sóng phản ứng theo âm lượng Micro thật
                            Circle()
                                .stroke(
                                    (bridge.isGamingMode ? Color.orange : Color.green).opacity(0.35),
                                    lineWidth: 3
                                )
                                .frame(
                                    width: 116 + (bridge.isMicMuted ? 0 : micMonitor.level * 56),
                                    height: 116 + (bridge.isMicMuted ? 0 : micMonitor.level * 56)
                                )
                                .animation(.easeOut(duration: 0.08), value: micMonitor.level)

                            Circle()
                                .fill(Color.white.opacity(0.1))
                                .frame(width: 108, height: 108)

                            Image(systemName: bridge.isGamingMode ? "gamecontroller.fill" : "waveform")
                                .font(.system(size: 42, weight: .semibold))
                                .foregroundColor(bridge.isGamingMode ? .orange : .green)
                        }
                    }

                    Text(bridge.activeCallTarget.isEmpty ? "Squad Voice" : bridge.activeCallTarget)
                        .font(.title2.bold())
                        .foregroundColor(.white)
                        .shadow(radius: 4)

                    Text("\(bridge.callState) · \(bridge.formattedCallDuration)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundColor(.white.opacity(0.82))
                }

                // Bảng thông số mạng chống lag game
                HStack(spacing: 10) {
                    CallTelemetryTile(
                        title: "Băng thông",
                        value: bridge.isGamingMode ? "20 kbps" : (bridge.isVideoCall ? "1.2 Mbps" : "48 kbps"),
                        accent: bridge.isGamingMode ? .orange : .green
                    )
                    CallTelemetryTile(
                        title: "Độ trễ Mic",
                        value: bridge.isGamingMode ? "10 ms" : "20 ms",
                        accent: .green
                    )
                    CallTelemetryTile(
                        title: "TikTok nền",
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
                        label: bridge.isMicMuted ? "Đang tắt" : "Micro",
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
                .padding(.bottom, 26)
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
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(accent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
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
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 54, height: 54)
                    .background(active ? activeColor : Color.black.opacity(0.45))
                    .foregroundColor(active && activeColor == .white ? .black : .white)
                    .clipShape(Circle())
                Text(label)
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.9))
            }
        }
    }
}
