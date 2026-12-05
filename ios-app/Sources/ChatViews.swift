import SwiftUI
import UIKit

enum ChatFilterOption: String, CaseIterable {
    case all = "Tất cả"
    case groups = "Nhóm & Squad"
    case direct = "Cá nhân"
}

struct ChatHomeView: View {
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var session = AppSessionStore.shared

    @State private var searchText = ""
    @State private var filter: ChatFilterOption = .all
    @State private var showCreateGroup = false

    private var filteredRemoteChats: [RemoteChat] {
        session.remoteChats.filter { chat in
            let passFilter: Bool
            switch filter {
            case .all: passFilter = true
            case .groups: passFilter = chat.isGroup
            case .direct: passFilter = !chat.isGroup
            }
            guard passFilter else { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return true }
            return chat.name.lowercased().contains(q)
                || chat.lastMessage.lowercased().contains(q)
                || chat.peerUsername.lowercased().contains(q)
        }
    }

    private var filteredLocalRooms: [ChatRoom] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return bridge.rooms }
        return bridge.rooms.filter {
            $0.name.lowercased().contains(q) || $0.lastMessage.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationView {
            List {
                // Dải bạn bè Online + nút nhanh CallKit Gaming Voice (kiểu Messenger + Zalo + Discord)
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            // Nút tạo nhóm mới
                            Button {
                                showCreateGroup = true
                            } label: {
                                VStack(spacing: 5) {
                                    ZStack {
                                        Circle()
                                            .fill(Color.orange.opacity(0.18))
                                            .frame(width: 52, height: 52)
                                        Image(systemName: "person.badge.plus")
                                            .font(.system(size: 21, weight: .bold))
                                            .foregroundColor(.orange)
                                    }
                                    Text("Tạo nhóm")
                                        .font(.caption2.bold())
                                        .foregroundColor(.primary)
                                }
                            }
                            .buttonStyle(.plain)

                            // Nút vào nhanh Gaming Voice CallKit
                            Button {
                                bridge.beginCall(
                                    targetId: "squad-global",
                                    targetName: "Squad Leo Rank 5v5",
                                    video: false,
                                    gamingVoice: true
                                )
                            } label: {
                                VStack(spacing: 5) {
                                    ZStack {
                                        Circle()
                                            .fill(
                                                LinearGradient(
                                                    gradient: Gradient(colors: [Color.orange, Color.pink]),
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                            .frame(width: 52, height: 52)
                                        Image(systemName: "gamecontroller.fill")
                                            .font(.system(size: 21, weight: .bold))
                                            .foregroundColor(.white)
                                    }
                                    Text("Game Voice")
                                        .font(.caption2.bold())
                                        .foregroundColor(.orange)
                                }
                            }
                            .buttonStyle(.plain)

                            // Bạn bè đang hoạt động
                            ForEach(session.friends) { friend in
                                Button {
                                    bridge.beginCall(
                                        targetId: friend.id,
                                        targetName: friend.displayName,
                                        video: false,
                                        gamingVoice: true,
                                        remoteCalleeId: friend.id
                                    )
                                } label: {
                                    VStack(spacing: 5) {
                                        UserAvatarView(
                                            url: friend.avatarUrl,
                                            name: friend.displayName,
                                            symbol: nil,
                                            size: 52,
                                            isOnline: friend.isOnline
                                        )
                                        Text(friend.displayName)
                                            .font(.caption2)
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                            .frame(width: 56)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }

                    Picker("Lọc hội thoại", selection: $filter) {
                        ForEach(ChatFilterOption.allCases, id: \.self) { opt in
                            Text(opt.rawValue).tag(opt)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // Danh sách Chat Cloud (Nhóm, Squad Voice, Tin nhắn riêng đồng bộ hosting)
                if !session.authToken.isEmpty {
                    Section(header: Text("Nhóm & Tin nhắn Cloud (\(filteredRemoteChats.count))")) {
                        if filteredRemoteChats.isEmpty {
                            Text("Bấm nút + góc trên để tạo nhóm chat hoặc tìm @user để nhắn tin!")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(filteredRemoteChats) { chat in
                                NavigationLink(destination: RemoteChatDetailView(chat: chat)) {
                                    RemoteChatRow(chat: chat)
                                }
                            }
                        }
                    }
                }

                // Phòng Chat Local-First SQLite WAL (luôn chạy siêu tốc kể cả khi mất mạng)
                Section(header: Text("Lõi Rust Local-First WAL (\(filteredLocalRooms.count))")) {
                    ForEach(filteredLocalRooms, id: \.id) { room in
                        NavigationLink(destination: ChatRoomDetailView(room: room)) {
                            ChatRoomRow(room: room)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $searchText, prompt: "Tìm nhóm, tin nhắn hoặc @username...")
            .navigationTitle("SuperChat")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showCreateGroup = true
                    } label: {
                        Image(systemName: "plus.bubble.fill")
                            .foregroundColor(.orange)
                    }
                    Button {
                        bridge.beginCall(
                            targetId: "general",
                            targetName: "Video Call HD",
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
                Task {
                    await session.refreshChats()
                    await session.refreshFriends()
                }
            }
            .sheet(isPresented: $showCreateGroup) {
                CreateGroupSheet()
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct RemoteChatRow: View {
    let chat: RemoteChat

    var body: some View {
        HStack(spacing: 12) {
            UserAvatarView(
                url: chat.avatarUrl,
                name: chat.name,
                symbol: chat.avatarUrl.isEmpty && chat.isGroup ? chat.avatarSymbol : nil,
                size: 48,
                isOnline: chat.isOnline
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(chat.name)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    if chat.isVoiceSquad {
                        Text("SQUAD")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.2))
                            .foregroundColor(.orange)
                            .cornerRadius(4)
                    } else if chat.isGroup {
                        Text("\(chat.memberCount) TV")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.18))
                            .foregroundColor(.blue)
                            .cornerRadius(4)
                    }
                    Spacer()
                    Text(formatRelativeTime(chat.lastTimestamp))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                Text(chat.lastMessage)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }
}

/// Màn hình tạo nhóm chat / Squad Gaming Voice (kiểu Telegram + Discord + Zalo).
struct CreateGroupSheet: View {
    @ObservedObject private var session = AppSessionStore.shared
    @Environment(\.presentationMode) private var presentationMode

    @State private var name = ""
    @State private var descriptionText = ""
    @State private var isVoiceSquad = true
    @State private var selectedFriendIDs: Set<String> = []
    @State private var extraUsernames = ""
    @State private var isCreating = false
    @State private var errorMsg = ""

    var body: some View {
        NavigationView {
            Form {
                if session.authToken.isEmpty {
                    Section {
                        Text("Hãy đăng nhập bằng Số điện thoại hoặc @username để tạo nhóm chat Cloud và mời bạn bè!")
                            .font(.subheadline)
                            .foregroundColor(.orange)
                        Button("Chuyển tới Đăng nhập / Tạo tài khoản") {
                            presentationMode.wrappedValue.dismiss()
                            session.logout()
                        }
                    }
                } else {
                    Section(header: Text("Thông tin nhóm")) {
                        TextField("Tên nhóm (VD: Team Liên Quân Tối Nay)", text: $name)
                        TextField("Mô tả ngắn (tuỳ chọn)", text: $descriptionText)
                        Toggle(isOn: $isVoiceSquad) {
                            Label("Bật phòng Gaming Voice Squad (Discord Style)", systemImage: "gamecontroller.fill")
                        }
                        .tint(.orange)
                    }

                    Section(header: Text("Mời thêm bằng @username (cách nhau dấu phẩy)")) {
                        TextField("VD: @minh_carry, @linh_sp", text: $extraUsernames)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                    }

                    if !session.friends.isEmpty {
                        Section(header: Text("Chọn nhanh bạn bè (\(selectedFriendIDs.count))")) {
                            ForEach(session.friends) { f in
                                Button {
                                    if selectedFriendIDs.contains(f.id) {
                                        selectedFriendIDs.remove(f.id)
                                    } else {
                                        selectedFriendIDs.insert(f.id)
                                    }
                                } label: {
                                    HStack {
                                        UserAvatarView(url: f.avatarUrl, name: f.displayName, symbol: nil, size: 34, isOnline: f.isOnline)
                                        VStack(alignment: .leading) {
                                            Text(f.displayName).font(.subheadline.bold()).foregroundColor(.primary)
                                            Text("@\(f.username)").font(.caption2).foregroundColor(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: selectedFriendIDs.contains(f.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundColor(selectedFriendIDs.contains(f.id) ? .orange : .gray)
                                    }
                                }
                            }
                        }
                    }

                    if !errorMsg.isEmpty {
                        Section {
                            Text(errorMsg).font(.caption).foregroundColor(.red)
                        }
                    }
                }
            }
            .navigationTitle("Tạo Nhóm / Squad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Huỷ") { presentationMode.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        createNow()
                    } label: {
                        if isCreating { ProgressView() } else { Text("Tạo").bold().foregroundColor(.orange) }
                    }
                    .disabled(session.authToken.isEmpty || isCreating || name.trimmingCharacters(in: .whitespaces).count < 2)
                }
            }
        }
    }

    private func createNow() {
        isCreating = true
        errorMsg = ""
        var refs = Array(selectedFriendIDs)
        let extras = extraUsernames
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        refs.append(contentsOf: extras)

        Task {
            do {
                _ = try await session.createGroup(
                    name: name,
                    description: descriptionText,
                    isVoiceSquad: isVoiceSquad,
                    memberRefs: refs
                )
                SoundEffectEngine.shared.playGamingModeActivated()
                presentationMode.wrappedValue.dismiss()
            } catch {
                errorMsg = error.localizedDescription
            }
            isCreating = false
        }
    }
}

/// Khung chat Cloud hoàn chỉnh: đồng bộ tự động, gửi ảnh từ iPhone, thả cảm xúc Emoji, thêm bạn @user, gọi CallKit.
struct RemoteChatDetailView: View {
    let chat: RemoteChat
    @ObservedObject private var session = AppSessionStore.shared
    @ObservedObject private var bridge = CoreBridge.shared

    @State private var draft = ""
    @State private var showPhotoPicker = false
    @State private var showInviteAlert = false
    @State private var inviteHandle = ""
    @State private var inviteNotice = ""
    @State private var isSending = false

    private let pollTimer = Timer.publish(every: 3.0, on: .main, in: .common).autoconnect()
    private let reactionSet = ["❤️", "🔥", "😂", "👍", "🎮"]

    private var messages: [RemoteMessage] {
        session.remoteMessages[chat.id] ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            if !inviteNotice.isEmpty {
                Text(inviteNotice)
                    .font(.caption.bold())
                    .foregroundColor(.green)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(Color.green.opacity(0.12))
            }

            if showInviteAlert && chat.isGroup {
                HStack(spacing: 8) {
                    TextField("Nhập @username để thêm vào nhóm...", text: $inviteHandle)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .padding(8)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(10)
                    Button("Thêm") {
                        let h = inviteHandle.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !h.isEmpty else { return }
                        Task {
                            do {
                                try await session.addMemberToGroup(chatId: chat.id, username: h)
                                inviteHandle = ""
                                showInviteAlert = false
                                inviteNotice = "Đã mời \(h) vào nhóm!"
                            } catch {
                                inviteNotice = error.localizedDescription
                            }
                        }
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.orange)
                    .foregroundColor(.white)
                    .cornerRadius(10)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(messages) { msg in
                            RemoteMessageBubble(
                                message: msg,
                                isMe: msg.senderId == session.currentUser?.id,
                                reactionSet: reactionSet
                            ) { emoji in
                                Task { await session.reactToMessage(chatId: chat.id, messageId: msg.id, emoji: emoji) }
                            }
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
                    Task { await session.fetchMessages(chatId: chat.id) }
                }
                .onReceive(pollTimer) { _ in
                    Task { await session.fetchMessages(chatId: chat.id) }
                }
            }

            Divider()

            HStack(spacing: 10) {
                Button {
                    showPhotoPicker = true
                } label: {
                    Image(systemName: "photo.fill")
                        .font(.system(size: 22))
                        .foregroundColor(.orange)
                }

                TextField("Nhắn tin hoặc nhấn giữ để thả cảm xúc...", text: $draft)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(20)

                Button {
                    sendText()
                } label: {
                    if isSending {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 32))
                            .foregroundColor(draft.trimmingCharacters(in: .whitespaces).isEmpty ? .gray : .orange)
                    }
                }
                .disabled(isSending || draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(.systemBackground))
        }
        .navigationTitle(chat.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if chat.isGroup {
                    Button {
                        showInviteAlert.toggle()
                    } label: {
                        Image(systemName: "person.badge.plus")
                    }
                }
                Button {
                    bridge.beginCall(
                        targetId: chat.id,
                        targetName: chat.name,
                        video: false,
                        gamingVoice: true,
                        remoteCalleeId: chat.peerUserId
                    )
                } label: {
                    Image(systemName: "gamecontroller.fill")
                        .foregroundColor(.orange)
                }
                Button {
                    bridge.beginCall(
                        targetId: chat.id,
                        targetName: chat.name,
                        video: true,
                        gamingVoice: false,
                        remoteCalleeId: chat.peerUserId
                    )
                } label: {
                    Image(systemName: "video.fill")
                }
            }
        }
        .sheet(isPresented: $showPhotoPicker) {
            ImagePickerSheet { img in
                sendImage(img)
            }
        }
    }

    private func sendText() {
        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        draft = ""
        isSending = true
        Task {
            _ = try? await session.sendRemoteMessage(chatId: chat.id, content: clean)
            isSending = false
        }
    }

    private func sendImage(_ img: UIImage) {
        isSending = true
        Task {
            _ = try? await session.sendRemoteMessage(chatId: chat.id, content: "", image: img)
            isSending = false
        }
    }
}

private struct RemoteMessageBubble: View {
    let message: RemoteMessage
    let isMe: Bool
    let reactionSet: [String]
    let onReact: (String) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if isMe { Spacer(minLength: 42) } else {
                UserAvatarView(url: message.senderAvatar, name: message.senderName, symbol: nil, size: 28)
            }

            VStack(alignment: isMe ? .trailing : .leading, spacing: 4) {
                if !isMe {
                    Text("\(message.senderName) @\(message.senderUsername)")
                        .font(.caption2.bold())
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 4)
                }

                VStack(alignment: .leading, spacing: 6) {
                    if let url = URL(string: message.imageUrl), !message.imageUrl.isEmpty {
                        AsyncImage(url: url) { phase in
                            if case .success(let image) = phase {
                                image
                                    .resizable()
                                    .scaledToFill()
                                    .frame(maxWidth: 230, maxHeight: 240)
                                    .clipped()
                                    .cornerRadius(12)
                            }
                        }
                    }

                    if !message.content.isEmpty {
                        Text(message.content)
                            .font(.subheadline)
                            .foregroundColor(isMe ? .white : .primary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(isMe ? Color.orange : Color(.secondarySystemBackground))
                .cornerRadius(16)
                .contextMenu {
                    ForEach(reactionSet, id: \.self) { emoji in
                        Button("Thả cảm xúc \(emoji)") {
                            onReact(emoji)
                        }
                    }
                }

                if !message.reactions.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(message.reactions.sorted(by: { $0.key < $1.key }), id: \.key) { k, v in
                            Text("\(k) \(v)")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(.tertiarySystemBackground))
                                .cornerRadius(10)
                        }
                    }
                }

                Text(formatShortTime(message.timestamp))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 4)
            }

            if !isMe { Spacer(minLength: 42) }
        }
    }
}

private struct ChatRoomRow: View {
    let room: ChatRoom

    var body: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(room.id == "squad-gaming" ? Color.orange.opacity(0.18) : Color.blue.opacity(0.16))
                    .frame(width: 46, height: 46)
                    .overlay(
                        Image(systemName: room.avatarSymbol)
                            .font(.system(size: 19, weight: .semibold))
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
        .padding(.vertical, 3)
    }
}

struct ChatRoomDetailView: View {
    let room: ChatRoom
    @ObservedObject private var bridge = CoreBridge.shared
    @State private var draft = ""

    private let quickReplies = [
        "Vào game thôi anh em!",
        "Bật Gaming Voice CallKit 20kbps nha",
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
