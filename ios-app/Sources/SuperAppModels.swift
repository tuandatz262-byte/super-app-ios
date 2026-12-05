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
        id = try c.decode(String.self, forKey: .id)
        chatId = (try? c.decode(String.self, forKey: .chatId)) ?? ""
        senderId = (try? c.decode(String.self, forKey: .senderId)) ?? ""
        senderName = (try? c.decode(String.self, forKey: .senderName)) ?? "Thành viên"
        senderUsername = (try? c.decode(String.self, forKey: .senderUsername)) ?? ""
        senderAvatar = (try? c.decode(String.self, forKey: .senderAvatar)) ?? ""
        content = (try? c.decode(String.self, forKey: .content)) ?? ""
        imageUrl = (try? c.decode(String.self, forKey: .imageUrl)) ?? ""
        reactions = (try? c.decode([String: Int].self, forKey: .reactions)) ?? [:]
        timestamp = (try? c.decode(Int64.self, forKey: .timestamp)) ?? 0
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
}

struct IncomingCallSignal: Codable, Equatable {
    let callId: String
    let callerId: String
    let callerName: String
    let callerUsername: String
    let isVideo: Bool
    let isGamingMode: Bool

    enum CodingKeys: String, CodingKey {
        case callId = "call_id"
        case callerId = "caller_id"
        case callerName = "caller_name"
        case callerUsername = "caller_username"
        case isVideo = "is_video"
        case isGamingMode = "is_gaming_mode"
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
