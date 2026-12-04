import SwiftUI

struct ChatHomeView: View {
    @ObservedObject private var bridge = CoreBridge.shared
    @State private var searchText = ""

    private var filteredRooms: [ChatRoom] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return bridge.rooms
        }
        let q = searchText.lowercased()
        return bridge.rooms.filter {
            $0.name.lowercased().contains(q) || $0.lastMessage.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationView {
            List {
                // Trạng thái lõi Rust & nút vào nhanh Gaming Voice
                Section {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(bridge.isConnected ? Color.green : Color.orange)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Rust Core · SQLite WAL")
                                .font(.caption.bold())
                            Text(bridge.connectionStatus)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button {
                            bridge.beginCall(
                                targetId: "squad-gaming",
                                targetName: "Squad Leo Rank 5v5",
                                video: false,
                                gamingVoice: true
                            )
                        } label: {
                            Label("Game Voice", systemImage: "gamecontroller.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.orange)
                                .foregroundColor(.white)
                                .cornerRadius(10)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                }

                Section(header: Text("Cuộc trò chuyện (\(filteredRooms.count))")) {
                    ForEach(filteredRooms, id: \.id) { room in
                        NavigationLink(destination: ChatRoomDetailView(room: room)) {
                            ChatRoomRow(room: room)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $searchText, prompt: "Tìm nhóm chat hoặc nội dung...")
            .navigationTitle("SuperChat")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        bridge.beginCall(
                            targetId: "squad-gaming",
                            targetName: "Squad Leo Rank 5v5",
                            video: false,
                            gamingVoice: true
                        )
                    } label: {
                        Image(systemName: "gamecontroller.fill")
                            .foregroundColor(.orange)
                    }
                    Button {
                        bridge.beginCall(
                            targetId: "general",
                            targetName: "Hội Bạn Thân Sài Gòn",
                            video: true,
                            gamingVoice: false
                        )
                    } label: {
                        Image(systemName: "video.fill")
                    }
                }
            }
            .onAppear {
                bridge.reloadRoomsAndCache()
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct ChatRoomRow: View {
    let room: ChatRoom

    var body: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(room.id == "squad-gaming" ? Color.orange.opacity(0.18) : Color.blue.opacity(0.16))
                    .frame(width: 48, height: 48)
                    .overlay(
                        Image(systemName: room.avatarSymbol)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(room.id == "squad-gaming" ? .orange : .blue)
                    )

                if room.isOnline {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(room.name)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Spacer()
                    if room.lastTimestamp > 0 {
                        Text(formatShortTime(room.lastTimestamp))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                Text(room.lastMessage)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}

struct ChatRoomDetailView: View {
    let room: ChatRoom
    @ObservedObject private var bridge = CoreBridge.shared
    @State private var draft = ""

    private let quickReplies = [
        "Vào game thôi anh em!",
        "Bật Gaming Mode 20kbps nha",
        "Đợi 2 phút mình vào mic",
        "Test SQLite WAL <1ms"
    ]

    private var messages: [ChatMessage] {
        bridge.messagesByChat[room.id] ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(messages, id: \.id) { msg in
                            MessageBubbleView(message: msg)
                                .id(msg.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .onChange(of: messages.count) { _ in
                    if let last = messages.last {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                .onAppear {
                    bridge.loadMessages(for: room.id)
                    if let last = messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            // Gợi ý nhắn nhanh 1 chạm
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickReplies, id: \.self) { chip in
                        Button(chip) {
                            bridge.sendMessage(chatId: room.id, content: chip)
                        }
                        .font(.caption)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(14)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }

            Divider()

            HStack(spacing: 10) {
                TextField("Nhắn tin siêu tốc (SQLite WAL)...", text: $draft)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(20)

                Button {
                    let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    bridge.sendMessage(chatId: room.id, content: clean)
                    draft = ""
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 32))
                        .foregroundColor(draft.trimmingCharacters(in: .whitespaces).isEmpty ? .gray : .orange)
                }
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(.systemBackground))
        }
        .navigationTitle(room.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    bridge.beginCall(targetId: room.id, targetName: room.name, video: false, gamingVoice: true)
                } label: {
                    Image(systemName: "gamecontroller.fill")
                        .foregroundColor(.orange)
                }
                Button {
                    bridge.beginCall(targetId: room.id, targetName: room.name, video: true, gamingVoice: false)
                } label: {
                    Image(systemName: "video.fill")
                }
            }
        }
    }
}

private struct MessageBubbleView: View {
    let message: ChatMessage
    private var isMe: Bool { message.senderId == "me" }

    var body: some View {
        HStack {
            if isMe { Spacer(minLength: 44) }
            VStack(alignment: isMe ? .trailing : .leading, spacing: 4) {
                if !isMe {
                    Text(message.senderName)
                        .font(.caption2.bold())
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 4)
                }
                Text(message.content)
                    .font(.subheadline)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(isMe ? Color.orange : Color(.secondarySystemBackground))
                    .foregroundColor(isMe ? .white : .primary)
                    .cornerRadius(16)

                HStack(spacing: 4) {
                    Text(formatShortTime(message.timestamp))
                    if isMe {
                        Image(systemName: "checkmark")
                    }
                }
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .padding(.horizontal, 4)
            }
            if !isMe { Spacer(minLength: 44) }
        }
    }
}

private func formatShortTime(_ ts: Int64) -> String {
    let date = Date(timeIntervalSince1970: TimeInterval(ts))
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f.string(from: date)
}
