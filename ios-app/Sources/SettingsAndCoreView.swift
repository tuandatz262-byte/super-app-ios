import SwiftUI

struct SettingsAndCoreView: View {
    @ObservedObject private var bridge = CoreBridge.shared
    @State private var cacheNotice: String = ""

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Động cơ lõi Rust (UniFFI)")) {
                    HStack {
                        Label("Trạng thái kết nối", systemImage: "cpu")
                        Spacer()
                        Text(bridge.connectionStatus)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Label("Cơ sở dữ liệu", systemImage: "cylinder.split.1x2")
                        Spacer()
                        Text("SQLite WAL (Local-First)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.green)
                    }
                    HStack {
                        Label("Chế độ âm thanh", systemImage: "waveform")
                        Spacer()
                        Text(bridge.audioProfileNote)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                Section(header: Text("Kết nối WebSocket Chat Server")) {
                    TextField("wss://your-server.com/ws", text: $bridge.wsEndpoint)
                        .keyboardType(.URL)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)

                    SecureField("Auth Token (tuỳ chọn)", text: $bridge.wsAuthToken)

                    Button {
                        bridge.connectWebSocket()
                    } label: {
                        Label("Kết nối máy chủ WebSocket", systemImage: "bolt.horizontal.fill")
                    }
                }

                Section(header: Text("Bộ nhớ đệm Video (Rust Disk LRU)")) {
                    HStack {
                        Text("Số video đã tải trước")
                        Spacer()
                        Text("\(bridge.cacheFileCount) tệp")
                            .font(.subheadline.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("Dung lượng đang dùng")
                        Spacer()
                        Text(bridge.formattedCacheMB)
                            .font(.subheadline.monospacedDigit())
                            .foregroundColor(.orange)
                    }
                    Button(role: .destructive) {
                        let freed = bridge.purgeVideoCache()
                        let mb = Double(freed) / (1024.0 * 1024.0)
                        cacheNotice = String(format: "Đã giải phóng %.2f MB bộ nhớ đệm.", mb)
                    } label: {
                        Label("Xoá sạch bộ nhớ đệm Video", systemImage: "trash")
                    }

                    if !cacheNotice.isEmpty {
                        Text(cacheNotice)
                            .font(.caption)
                            .foregroundColor(.green)
                    }
                }

                Section(header: Text("Kiểm thử nhanh Gaming Voice & Giao diện")) {
                    Button {
                        bridge.beginCall(
                            targetId: "squad-gaming",
                            targetName: "Phòng Test Gaming Voice",
                            video: false,
                            gamingVoice: true
                        )
                    } label: {
                        Label("Kích hoạt thử Gaming Voice (20kbps · 10ms)", systemImage: "gamecontroller.fill")
                            .foregroundColor(.orange)
                    }

                    Picker("Giao diện", selection: $bridge.themeOption) {
                        ForEach(AppThemeOption.allCases, id: \.self) { opt in
                            Text(opt.rawValue).tag(opt)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section(header: Text("Thông tin bản dựng")) {
                    HStack {
                        Text("Kiến trúc")
                        Spacer()
                        Text("Rust 2021 + UniFFI 0.28 + SwiftUI")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("Phiên bản")
                        Spacer()
                        Text("1.0.0 (Unsigned IPA Ready)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Lõi Rust")
            .onAppear {
                bridge.refreshCacheStats()
            }
        }
        .navigationViewStyle(.stack)
    }
}
