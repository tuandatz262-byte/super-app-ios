import SwiftUI

struct UserProfile: Codable, Equatable {
    let id: String
    var phone: String
    let email: String
    var username: String
    var displayName: String
    var avatarUrl: String
    var coverUrl: String
    var bio: String
    var statusText: String
    var friendsCount: Int
    var groupsCount: Int
    var postsCount: Int

    enum CodingKeys: String, CodingKey {
        case id, phone, email, username, bio
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case coverUrl = "cover_url"
        case statusText = "status_text"
        case friendsCount = "friends_count"
        case groupsCount = "groups_count"
        case postsCount = "posts_count"
    }

    init(
        id: String,
        phone: String = "",
        email: String = "",
        username: String,
        displayName: String,
        avatarUrl: String = "",
        coverUrl: String = "",
        bio: String = "",
        statusText: String = "",
        friendsCount: Int = 0,
        groupsCount: Int = 0,
        postsCount: Int = 0
    ) {
        self.id = id
        self.phone = phone
        self.email = email
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.coverUrl = coverUrl
        self.bio = bio
        self.statusText = statusText
        self.friendsCount = friendsCount
        self.groupsCount = groupsCount
        self.postsCount = postsCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        email = (try? c.decode(String.self, forKey: .email)) ?? ""
        let rawPhone = (try? c.decode(String.self, forKey: .phone)) ?? ""
        if !rawPhone.isEmpty {
            phone = rawPhone
        } else if email.hasSuffix("@phone.superapp.vn") {
            phone = email.replacingOccurrences(of: "@phone.superapp.vn", with: "")
        } else {
            phone = ""
        }
        username = (try? c.decode(String.self, forKey: .username)) ?? ""
        displayName = (try? c.decode(String.self, forKey: .displayName)) ?? username
        avatarUrl = (try? c.decode(String.self, forKey: .avatarUrl)) ?? ""
        coverUrl = (try? c.decode(String.self, forKey: .coverUrl)) ?? ""
        bio = (try? c.decode(String.self, forKey: .bio)) ?? ""
        statusText = (try? c.decode(String.self, forKey: .statusText)) ?? ""
        friendsCount = (try? c.decode(Int.self, forKey: .friendsCount)) ?? 0
        groupsCount = (try? c.decode(Int.self, forKey: .groupsCount)) ?? 0
        postsCount = (try? c.decode(Int.self, forKey: .postsCount)) ?? 0
    }
}

private extension KeyedDecodingContainer {
    func flexString(_ key: Key, default def: String = "") -> String {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int64.self, forKey: key) { return String(i) }
        return def
    }

    func flexInt(_ key: Key, default def: Int = 0) -> Int {
        if let i = try? decode(Int.self, forKey: key) { return i }
        if let s = try? decode(String.self, forKey: key), let i = Int(s) { return i }
        return def
    }

    func flexInt64(_ key: Key, default def: Int64 = 0) -> Int64 {
        if let i = try? decode(Int64.self, forKey: key) { return i }
        if let s = try? decode(String.self, forKey: key), let i = Int64(s) { return i }
        return def
    }

    func flexBool(_ key: Key, default def: Bool = false) -> Bool {
        if let b = try? decode(Bool.self, forKey: key) { return b }
        if let i = try? decode(Int.self, forKey: key) { return i != 0 }
        if let s = try? decode(String.self, forKey: key) { return s == "1" || s.lowercased() == "true" }
        return def
    }
}

struct PublicUser: Codable, Identifiable, Equatable {
    let id: String
    let username: String
    let displayName: String
    let avatarUrl: String
    let bio: String
    let statusText: String
    let isOnline: Bool
    let relation: String // none | friends | outgoing | incoming

    enum CodingKeys: String, CodingKey {
        case id, username, bio, relation
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case statusText = "status_text"
        case isOnline = "is_online"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id, default: UUID().uuidString)
        username = c.flexString(.username)
        let dn = c.flexString(.displayName)
        displayName = dn.isEmpty ? username : dn
        avatarUrl = c.flexString(.avatarUrl)
        bio = c.flexString(.bio)
        statusText = c.flexString(.statusText)
        isOnline = c.flexBool(.isOnline)
        relation = c.flexString(.relation, default: "none")
    }
}

struct RemoteChat: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let description: String
    let avatarUrl: String
    let avatarSymbol: String
    let isGroup: Bool
    let isVoiceSquad: Bool
    let memberCount: Int
    let peerUserId: String
    let peerUsername: String
    let isOnline: Bool
    let lastMessage: String
    let lastTimestamp: Int64

    enum CodingKeys: String, CodingKey {
        case id, name, description
        case avatarUrl = "avatar_url"
        case avatarSymbol = "avatar_symbol"
        case isGroup = "is_group"
        case isVoiceSquad = "is_voice_squad"
        case memberCount = "member_count"
        case peerUserId = "peer_user_id"
        case peerUsername = "peer_username"
        case isOnline = "is_online"
        case lastMessage = "last_message"
        case lastTimestamp = "last_timestamp"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id, default: UUID().uuidString)
        name = c.flexString(.name, default: "Hội thoại")
        description = c.flexString(.description)
        avatarUrl = c.flexString(.avatarUrl)
        avatarSymbol = c.flexString(.avatarSymbol, default: "bubble.left.and.bubble.right.fill")
        isGroup = c.flexBool(.isGroup)
        isVoiceSquad = c.flexBool(.isVoiceSquad)
        memberCount = c.flexInt(.memberCount, default: 1)
        peerUserId = c.flexString(.peerUserId)
        peerUsername = c.flexString(.peerUsername)
        isOnline = c.flexBool(.isOnline)
        lastMessage = c.flexString(.lastMessage)
        lastTimestamp = c.flexInt64(.lastTimestamp)
    }
}

struct RemoteMessage: Codable, Identifiable, Equatable {
    let id: String
    let chatId: String
    let senderId: String
    let senderName: String
    let senderUsername: String
    let senderAvatar: String
    let content: String
    let imageUrl: String
    let reactions: [String: Int]
    let timestamp: Int64

    enum CodingKeys: String, CodingKey {
        case id, content, reactions, timestamp
        case chatId = "chat_id"
        case senderId = "sender_id"
        case senderName = "sender_name"
        case senderUsername = "sender_username"
        case senderAvatar = "sender_avatar"
        case imageUrl = "image_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id, default: UUID().uuidString)
        chatId = c.flexString(.chatId)
        senderId = c.flexString(.senderId)
        senderName = c.flexString(.senderName, default: "Thành viên")
        senderUsername = c.flexString(.senderUsername)
        senderAvatar = c.flexString(.senderAvatar)
        content = c.flexString(.content)
        imageUrl = c.flexString(.imageUrl)
        reactions = (try? c.decode([String: Int].self, forKey: .reactions)) ?? [:]
        timestamp = c.flexInt64(.timestamp)
    }
}

struct FeedPost: Codable, Identifiable, Equatable {
    let id: String
    let authorId: String
    let authorName: String
    let authorUsername: String
    let authorAvatar: String
    let content: String
    let imageUrl: String
    var likesCount: Int
    var isLiked: Bool
    var commentsCount: Int
    let timestamp: Int64

    enum CodingKeys: String, CodingKey {
        case id, content, timestamp
        case authorId = "author_id"
        case authorName = "author_name"
        case authorUsername = "author_username"
        case authorAvatar = "author_avatar"
        case imageUrl = "image_url"
        case likesCount = "likes_count"
        case isLiked = "is_liked"
        case commentsCount = "comments_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id, default: UUID().uuidString)
        authorId = c.flexString(.authorId)
        authorName = c.flexString(.authorName, default: "Thành viên")
        authorUsername = c.flexString(.authorUsername)
        authorAvatar = c.flexString(.authorAvatar)
        content = c.flexString(.content)
        imageUrl = c.flexString(.imageUrl)
        likesCount = c.flexInt(.likesCount)
        isLiked = c.flexBool(.isLiked)
        commentsCount = c.flexInt(.commentsCount)
        timestamp = c.flexInt64(.timestamp)
    }
}

struct PostComment: Codable, Identifiable, Equatable {
    let id: String
    let authorName: String
    let authorUsername: String
    let authorAvatar: String
    let content: String
    let timestamp: Int64

    enum CodingKeys: String, CodingKey {
        case id, content, timestamp
        case authorName = "author_name"
        case authorUsername = "author_username"
        case authorAvatar = "author_avatar"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id, default: UUID().uuidString)
        authorName = c.flexString(.authorName, default: "Thành viên")
        authorUsername = c.flexString(.authorUsername)
        authorAvatar = c.flexString(.authorAvatar)
        content = c.flexString(.content)
        timestamp = c.flexInt64(.timestamp)
    }
}

struct TikTokVideo: Codable, Identifiable, Equatable {
    let id: String
    let playUrl: String
    let coverUrl: String
    let authorUsername: String
    let authorName: String
    let authorAvatar: String
    let title: String
    let musicTitle: String
    let likesCount: Int
    let commentsCount: Int
    let sharesCount: Int

    enum CodingKeys: String, CodingKey {
        case id, title
        case playUrl = "play_url"
        case coverUrl = "cover_url"
        case authorUsername = "author_username"
        case authorName = "author_name"
        case authorAvatar = "author_avatar"
        case musicTitle = "music_title"
        case likesCount = "likes_count"
        case commentsCount = "comments_count"
        case sharesCount = "shares_count"
    }

    init(
        id: String,
        playUrl: String,
        coverUrl: String,
        authorUsername: String,
        authorName: String,
        authorAvatar: String,
        title: String,
        musicTitle: String,
        likesCount: Int,
        commentsCount: Int,
        sharesCount: Int
    ) {
        self.id = id
        self.playUrl = playUrl
        self.coverUrl = coverUrl
        self.authorUsername = authorUsername
        self.authorName = authorName
        self.authorAvatar = authorAvatar
        self.title = title
        self.musicTitle = musicTitle
        self.likesCount = likesCount
        self.commentsCount = commentsCount
        self.sharesCount = sharesCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playUrl = c.flexString(.playUrl)
        guard !playUrl.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .playUrl, in: c, debugDescription: "Empty play_url")
        }
        id = c.flexString(.id, default: "tt_\(UUID().uuidString.prefix(8))")
        coverUrl = c.flexString(.coverUrl)
        authorUsername = c.flexString(.authorUsername, default: "@tiktok_vn")
        authorName = c.flexString(.authorName, default: authorUsername)
        authorAvatar = c.flexString(.authorAvatar)
        title = c.flexString(.title)
        musicTitle = c.flexString(.musicTitle, default: "Âm thanh gốc")
        likesCount = c.flexInt(.likesCount)
        commentsCount = c.flexInt(.commentsCount)
        sharesCount = c.flexInt(.sharesCount)
    }

    func toRustVideoItem() -> VideoItem {
        VideoItem(
            id: id,
            url: playUrl,
            author: authorUsername,
            description: title,
            likesCount: UInt32(max(0, likesCount))
        )
    }
}

struct TikTokComment: Codable, Identifiable, Equatable {
    let id: String
    let authorName: String
    let authorUsername: String
    let authorAvatar: String
    let content: String
    let likesCount: Int
    let timestamp: Int64
    let source: String

    enum CodingKeys: String, CodingKey {
        case id, content, timestamp, source
        case authorName = "author_name"
        case authorUsername = "author_username"
        case authorAvatar = "author_avatar"
        case likesCount = "likes_count"
    }

    init(
        id: String,
        authorName: String,
        authorUsername: String,
        authorAvatar: String,
        content: String,
        likesCount: Int,
        timestamp: Int64,
        source: String
    ) {
        self.id = id
        self.authorName = authorName
        self.authorUsername = authorUsername
        self.authorAvatar = authorAvatar
        self.content = content
        self.likesCount = likesCount
        self.timestamp = timestamp
        self.source = source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id, default: "ttc_\(UUID().uuidString.prefix(8))")
        authorName = c.flexString(.authorName, default: "Người dùng TikTok")
        authorUsername = c.flexString(.authorUsername, default: "tiktok")
        authorAvatar = c.flexString(.authorAvatar)
        content = c.flexString(.content)
        likesCount = c.flexInt(.likesCount)
        timestamp = c.flexInt64(.timestamp)
        source = c.flexString(.source, default: "tiktok")
    }
}

struct IncomingCallSignal: Codable, Equatable {
    let callId: String
    let callerId: String
    let callerName: String
    let callerUsername: String
    let callerAvatar: String
    let chatName: String
    let isVideo: Bool
    let isGamingMode: Bool

    enum CodingKeys: String, CodingKey {
        case callId = "call_id"
        case callerId = "caller_id"
        case callerName = "caller_name"
        case callerUsername = "caller_username"
        case callerAvatar = "caller_avatar"
        case chatName = "chat_name"
        case isVideo = "is_video"
        case isGamingMode = "is_gaming_mode"
    }

    init(
        callId: String,
        callerId: String,
        callerName: String,
        callerUsername: String,
        callerAvatar: String = "",
        chatName: String = "",
        isVideo: Bool,
        isGamingMode: Bool
    ) {
        self.callId = callId
        self.callerId = callerId
        self.callerName = callerName
        self.callerUsername = callerUsername
        self.callerAvatar = callerAvatar
        self.chatName = chatName
        self.isVideo = isVideo
        self.isGamingMode = isGamingMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        callId = c.flexString(.callId)
        guard !callId.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .callId, in: c, debugDescription: "Missing call_id")
        }
        callerId = c.flexString(.callerId)
        callerName = c.flexString(.callerName, default: "Bạn bè")
        callerUsername = c.flexString(.callerUsername, default: "user")
        callerAvatar = c.flexString(.callerAvatar)
        chatName = c.flexString(.chatName)
        isVideo = c.flexBool(.isVideo)
        isGamingMode = c.flexBool(.isGamingMode)
    }
}

struct CallAudioChunk: Codable, Equatable {
    let seq: Int
    let dataB64: String

    enum CodingKeys: String, CodingKey {
        case seq
        case dataB64 = "data_b64"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = c.flexInt(.seq)
        dataB64 = c.flexString(.dataB64)
    }
}

struct CallVideoFrame: Codable, Equatable {
    let seq: Int
    let kind: String
    let dataB64: String

    enum CodingKeys: String, CodingKey {
        case seq, kind
        case dataB64 = "data_b64"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = c.flexInt(.seq)
        kind = c.flexString(.kind, default: "none")
        dataB64 = c.flexString(.dataB64)
    }
}

struct CallSyncResponse: Codable, Equatable {
    let ok: Bool
    let callId: String
    let status: String
    let answeredAt: Int
    let serverTime: Int
    let peerVideo: Bool
    let peerScreenSharing: Bool
    let peerGamingMode: Bool
    let peerFrameKind: String
    let audioChunks: [CallAudioChunk]
    let frame: CallVideoFrame?

    enum CodingKeys: String, CodingKey {
        case ok, status, frame
        case callId = "call_id"
        case answeredAt = "answered_at"
        case serverTime = "server_time"
        case peerVideo = "peer_video"
        case peerScreenSharing = "peer_screen_sharing"
        case peerGamingMode = "peer_gaming_mode"
        case peerFrameKind = "peer_frame_kind"
        case audioChunks = "audio_chunks"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.flexBool(.ok, default: true)
        callId = c.flexString(.callId)
        status = c.flexString(.status, default: "ended")
        answeredAt = c.flexInt(.answeredAt)
        serverTime = c.flexInt(.serverTime)
        peerVideo = c.flexBool(.peerVideo)
        peerScreenSharing = c.flexBool(.peerScreenSharing)
        peerGamingMode = c.flexBool(.peerGamingMode)
        peerFrameKind = c.flexString(.peerFrameKind, default: "none")
        audioChunks = (try? c.decode([CallAudioChunk].self, forKey: .audioChunks)) ?? []
        frame = try? c.decode(CallVideoFrame.self, forKey: .frame)
    }
}

/// Avatar hiển thị ảnh thật (AsyncImage) hoặc chữ cái đầu rực rỡ + chấm trạng thái Online.
struct UserAvatarView: View {
    let url: String
    let name: String
    let symbol: String?
    var size: CGFloat = 46
    var isOnline: Bool = false

    private var initials: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "S" }
        let parts = trimmed.split(separator: " ")
        if parts.count >= 2, let a = parts.first?.first, let b = parts.last?.first {
            return "\(a)\(b)".uppercased()
        }
        return String(trimmed.prefix(2)).uppercased()
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let validURL = URL(string: url), !url.isEmpty {
                    AsyncImage(url: validURL) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            placeholderCircle
                        }
                    }
                } else {
                    placeholderCircle
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())

            if isOnline {
                Circle()
                    .fill(Color.green)
                    .frame(width: max(10, size * 0.24), height: max(10, size * 0.24))
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
            }
        }
    }

    private var placeholderCircle: some View {
        ZStack {
            LinearGradient(
                gradient: Gradient(colors: [Color.orange, Color.pink.opacity(0.85)]),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            if let sym = symbol, !sym.isEmpty {
                Image(systemName: sym)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundColor(.white)
            } else {
                Text(initials)
                    .font(.system(size: size * 0.36, weight: .bold))
                    .foregroundColor(.white)
            }
        }
    }
}

func formatCompactNumber(_ n: Int) -> String {
    if n >= 1_000_000 {
        return String(format: "%.1fM", Double(n) / 1_000_000.0)
    } else if n >= 1_000 {
        return String(format: "%.1fK", Double(n) / 1_000.0)
    }
    return "\(n)"
}

func formatRelativeTime(_ ts: Int64) -> String {
    let diff = max(0, Int(Date().timeIntervalSince1970) - Int(ts))
    if diff < 60 { return "Vừa xong" }
    if diff < 3600 { return "\(diff / 60)p" }
    if diff < 86400 { return "\(diff / 3600)g" }
    let d = Date(timeIntervalSince1970: TimeInterval(ts))
    let f = DateFormatter()
    f.dateFormat = "dd/MM HH:mm"
    return f.string(from: d)
}
