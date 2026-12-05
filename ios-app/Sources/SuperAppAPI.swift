import Foundation
import SwiftUI
import UIKit

enum APIError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

/// Quản lý phiên đăng nhập tức thì bằng SĐT/@username, bạn bè, nhóm chat, bảng tin,
/// tín hiệu cuộc gọi CallKit và nguồn video TikTok trực tiếp (địa chỉ máy chủ ẩn hoàn toàn trong lõi Rust).
@MainActor
final class AppSessionStore: ObservableObject {
    static let shared = AppSessionStore()

    private let hiddenApiBaseURL: String
    @Published var authToken: String {
        didSet {
            UserDefaults.standard.set(authToken, forKey: "superapp_auth_token")
        }
    }
    @Published var currentUser: UserProfile?
    @Published var isGuestLocalMode: Bool = false

    // Dữ liệu mạng xã hội đồng bộ 100% giữa iPhone và Android
    @Published var remoteChats: [RemoteChat] = []
    @Published var remoteMessages: [String: [RemoteMessage]] = [:]
    @Published var friends: [PublicUser] = []
    @Published var incomingRequests: [PublicUser] = []
    @Published var outgoingRequests: [PublicUser] = []
    @Published var searchResults: [PublicUser] = []
    @Published var feedPosts: [FeedPost] = []
    @Published var tiktokVideos: [TikTokVideo] = []
    @Published var tiktokSourceLabel: String = "Đang tải TikTok VN..."
    @Published var isLoadingTikTok: Bool = false
    @Published var serverHealthLabel: String = "SuperApp Cloud · Đang kết nối..."

    private var pollTimer: Timer?
    private var handledCallIDs: Set<String> = []

    var isSignedIn: Bool {
        (!authToken.isEmpty && currentUser != nil) || isGuestLocalMode
    }

    private init() {
        // Giải mã địa chỉ API ẩn bên trong lõi mã máy Rust (không lưu chữ rõ hay hiển thị trên giao diện)
        self.hiddenApiBaseURL = getApiBaseUrl()
        self.authToken = UserDefaults.standard.string(forKey: "superapp_auth_token") ?? ""
        if let saved = UserDefaults.standard.data(forKey: "superapp_cached_user"),
           let decoded = try? JSONDecoder().decode(UserProfile.self, from: saved) {
            self.currentUser = decoded
        }
        startBackgroundPoller()
    }

    private func persistCurrentUser(_ user: UserProfile?) {
        self.currentUser = user
        if let u = user, let data = try? JSONEncoder().encode(u) {
            UserDefaults.standard.set(data, forKey: "superapp_cached_user")
        } else {
            UserDefaults.standard.removeObject(forKey: "superapp_cached_user")
        }
    }

    func enterLocalGuestMode() {
        isGuestLocalMode = true
        if currentUser == nil {
            currentUser = UserProfile(
                id: "local_guest",
                phone: "Chế độ Khách",
                email: "",
                username: "local_player",
                displayName: "Khách Local-First",
                avatarUrl: "",
                coverUrl: "",
                bio: "Chế độ Local-First SQLite WAL · Rust Core v2.5 Official",
                statusText: "Đang trải nghiệm",
                friendsCount: 0,
                groupsCount: 3,
                postsCount: 0
            )
        }
        Task {
            await loadTikTokFeed()
        }
    }

    func logout() {
        authToken = ""
        isGuestLocalMode = false
        persistCurrentUser(nil)
        remoteChats = []
        remoteMessages = [:]
        friends = []
        incomingRequests = []
        outgoingRequests = []
    }

    // MARK: - Low-level HTTP Helper (Endpoint ẩn hoàn toàn trong Rust Core)

    private func endpointURL(route: String, query: [String: String] = [:]) -> URL? {
        let base = hiddenApiBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
        let cleanRoute = route.hasPrefix("/") ? route : "/\(route)"
        var comps = URLComponents(string: "\(base)/index.php")
        var items = [URLQueryItem(name: "route", value: cleanRoute)]
        for (k, v) in query {
            items.append(URLQueryItem(name: k, value: v))
        }
        comps?.queryItems = items
        return comps?.url
    }

    private func requestJSON(
        method: String,
        route: String,
        query: [String: String] = [:],
        body: [String: Any]? = nil,
        authenticated: Bool = true
    ) async throws -> [String: Any] {
        guard let url = endpointURL(route: route, query: query) else {
            throw APIError.message("Không thể khởi tạo kết nối máy chủ.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated && !authToken.isEmpty {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            guard JSONSerialization.isValidJSONObject(body) else {
                throw APIError.message("Dữ liệu gửi không hợp lệ.")
            }
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, resp) = try await URLSession.shared.data(for: req)
        let httpCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]

        if httpCode >= 200 && httpCode < 300, let json = obj, (json["ok"] as? Bool) != false {
            return json
        }
        if let errMsg = obj?["error"] as? String, !errMsg.isEmpty {
            throw APIError.message(errMsg)
        }
        throw APIError.message("Máy chủ tạm thời không phản hồi (HTTP \(httpCode)). Vui lòng thử lại.")
    }

    private func decodeField<T: Decodable>(_ dict: [String: Any], key: String, as type: T.Type) -> T? {
        // Phải chặn NSNull() & kiểm tra isValidJSONObject trước khi gọi JSONSerialization.data —
        // tránh ngoại lệ Objective-C NSInvalidArgumentException không bắt được bằng try? làm văng app sau 5s!
        guard let raw = dict[key],
              !(raw is NSNull),
              JSONSerialization.isValidJSONObject(raw),
              let data = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func normalizePhone(_ raw: String) -> String {
        var digits = raw.filter(\.isNumber)
        if digits.hasPrefix("84") && digits.count >= 10 && digits.count <= 12 {
            digits = "0" + String(digits.dropFirst(2))
        }
        return digits
    }

    // MARK: - Auth Tức Thì Bằng SĐT & @username (KHÔNG CẦN OTP)

    func checkHealth() async {
        do {
            let json = try await requestJSON(method: "GET", route: "/health", authenticated: false)
            let users = (json["users"] as? Int) ?? 0
            serverHealthLabel = "SuperApp Cloud · Sẵn sàng (\(users) thành viên)"
        } catch {
            serverHealthLabel = "Đang ngoại tuyến · Chế độ Local-First"
        }
    }

    func registerInstant(phone: String, username: String, displayName: String, password: String) async throws {
        let cleanPhone = normalizePhone(phone)
        let cleanUser = username.lowercased().replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard cleanPhone.count >= 9 && cleanPhone.count <= 12 else {
            throw APIError.message("Số điện thoại không hợp lệ (nhập đủ 9–11 số, VD: 0912345678).")
        }
        guard password.count >= 6 else {
            throw APIError.message("Mật khẩu phải có ít nhất 6 ký tự.")
        }

        do {
            let json = try await requestJSON(
                method: "POST",
                route: "/auth/register",
                body: [
                    "phone": cleanPhone,
                    "username": cleanUser,
                    "display_name": cleanName.isEmpty ? cleanUser : cleanName,
                    "password": password
                ],
                authenticated: false
            )
            try await finishAuthSession(json: json)
            return
        } catch {
            // Dự phòng tương thích ngược nếu hosting còn bản cũ chưa có /auth/register (trả 404 hoặc 401 require_auth)
            let msg = error.localizedDescription
            let isLegacyRouteMiss = msg.contains("Route not found")
                || msg.contains("HTTP 404")
                || msg.contains("Vui lòng đăng nhập")
                || msg.contains("HTTP 401")
            if !isLegacyRouteMiss {
                throw error
            }
            let synthEmail = "\(cleanPhone)@phone.superapp.vn"
            let reqJson = try await requestJSON(
                method: "POST",
                route: "/auth/request-otp",
                body: [
                    "email": synthEmail,
                    "username": cleanUser,
                    "display_name": cleanName.isEmpty ? cleanUser : cleanName,
                    "password": password
                ],
                authenticated: false
            )
            let respText = (reqJson["message"] as? String) ?? ""
            if let range = respText.range(of: #"\b\d{6}\b"#, options: .regularExpression) {
                let code = String(respText[range])
                let verJson = try await requestJSON(
                    method: "POST",
                    route: "/auth/verify-otp",
                    body: ["email": synthEmail, "otp": code],
                    authenticated: false
                )
                try await finishAuthSession(json: verJson)
                return
            }
            throw APIError.message("Máy chủ đang đồng bộ đăng ký nhanh bằng SĐT. Hãy cập nhật hosting index.php v2.4!")
        }
    }

    func login(identifier: String, password: String) async throws {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let json = try await requestJSON(
                method: "POST",
                route: "/auth/login",
                body: ["identifier": trimmed, "password": password],
                authenticated: false
            )
            try await finishAuthSession(json: json)
        } catch {
            let phoneNorm = normalizePhone(trimmed)
            if phoneNorm.count >= 9 && !trimmed.contains("@") {
                let json = try await requestJSON(
                    method: "POST",
                    route: "/auth/login",
                    body: ["identifier": "\(phoneNorm)@phone.superapp.vn", "password": password],
                    authenticated: false
                )
                try await finishAuthSession(json: json)
                return
            }
            throw error
        }
    }

    private func finishAuthSession(json: [String: Any]) async throws {
        guard let token = json["token"] as? String,
              let user = decodeField(json, key: "user", as: UserProfile.self) else {
            throw APIError.message("Phản hồi xác thực không hợp lệ.")
        }
        isGuestLocalMode = false
        authToken = token
        persistCurrentUser(user)
        await syncAllAfterLogin()
    }

    func syncAllAfterLogin() async {
        await checkHealth()
        if !authToken.isEmpty {
            await refreshMe()
            await refreshChats()
            await refreshFriends()
            await refreshFeed()
        }
        if tiktokVideos.isEmpty {
            await loadTikTokFeed()
        }
    }

    // MARK: - Profile & Avatar / Cover

    func refreshMe() async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/me"),
           let u = decodeField(json, key: "user", as: UserProfile.self) {
            persistCurrentUser(u)
        }
    }

    func updateProfile(displayName: String, username: String, bio: String, statusText: String) async throws {
        guard !authToken.isEmpty else {
            if var local = currentUser {
                local.displayName = displayName
                local.username = username
                local.bio = bio
                local.statusText = statusText
                persistCurrentUser(local)
            }
            return
        }
        let json = try await requestJSON(
            method: "POST",
            route: "/me/profile",
            body: [
                "display_name": displayName,
                "username": username,
                "bio": bio,
                "status_text": statusText
            ]
        )
        if let u = decodeField(json, key: "user", as: UserProfile.self) {
            persistCurrentUser(u)
        }
    }

    func uploadAvatar(image: UIImage) async throws {
        guard !authToken.isEmpty else {
            throw APIError.message("Đăng nhập tài khoản để lưu ảnh đại diện lên máy chủ.")
        }
        guard let b64 = image.resizedBase64JPEG(maxDimension: 640, quality: 0.8) else {
            throw APIError.message("Không thể nén ảnh.")
        }
        let json = try await requestJSON(method: "POST", route: "/me/avatar", body: ["image_base64": b64])
        if let u = decodeField(json, key: "user", as: UserProfile.self) {
            persistCurrentUser(u)
        }
    }

    func uploadCover(image: UIImage) async throws {
        guard !authToken.isEmpty else {
            throw APIError.message("Đăng nhập tài khoản để lưu ảnh bìa lên máy chủ.")
        }
        guard let b64 = image.resizedBase64JPEG(maxDimension: 1200, quality: 0.78) else {
            throw APIError.message("Không thể nén ảnh bìa.")
        }
        let json = try await requestJSON(method: "POST", route: "/me/cover", body: ["image_base64": b64])
        if let u = decodeField(json, key: "user", as: UserProfile.self) {
            persistCurrentUser(u)
        }
    }

    // MARK: - Search @username & Friends

    func searchUsers(query: String) async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/users/search", query: ["q": query]),
           let list = decodeField(json, key: "users", as: [PublicUser].self) {
            searchResults = list
        }
    }

    func refreshFriends() async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/friends") {
            friends = decodeField(json, key: "friends", as: [PublicUser].self) ?? []
            incomingRequests = decodeField(json, key: "incoming", as: [PublicUser].self) ?? []
            outgoingRequests = decodeField(json, key: "outgoing", as: [PublicUser].self) ?? []
        }
    }

    func sendFriendRequest(targetUserId: String = "", username: String = "") async throws -> String {
        let json = try await requestJSON(
            method: "POST",
            route: "/friends/request",
            body: ["target_user_id": targetUserId, "username": username]
        )
        await refreshFriends()
        return (json["message"] as? String) ?? "Đã gửi lời mời kết bạn!"
    }

    func respondFriendRequest(requesterId: String, accept: Bool) async {
        _ = try? await requestJSON(
            method: "POST",
            route: "/friends/respond",
            body: ["requester_id": requesterId, "accept": accept]
        )
        await refreshFriends()
        await refreshChats()
    }

    // MARK: - Chats, Groups & Messages

    func refreshChats() async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/chats"),
           let list = decodeField(json, key: "chats", as: [RemoteChat].self) {
            remoteChats = list
        }
    }

    func openDM(with userId: String) async -> String? {
        guard !authToken.isEmpty else { return nil }
        if let json = try? await requestJSON(method: "POST", route: "/chats/dm", body: ["target_user_id": userId]),
           let chatId = json["chat_id"] as? String {
            await refreshChats()
            return chatId
        }
        return nil
    }

    func createGroup(name: String, description: String, isVoiceSquad: Bool, memberRefs: [String]) async throws -> String {
        let json = try await requestJSON(
            method: "POST",
            route: "/chats/group",
            body: [
                "name": name,
                "description": description,
                "is_voice_squad": isVoiceSquad,
                "avatar_symbol": isVoiceSquad ? "gamecontroller.fill" : "person.3.fill",
                "members": memberRefs
            ]
        )
        await refreshChats()
        await refreshMe()
        return (json["chat_id"] as? String) ?? ""
    }

    func addMemberToGroup(chatId: String, username: String) async throws {
        _ = try await requestJSON(
            method: "POST",
            route: "/chats/add-member",
            body: ["chat_id": chatId, "username": username]
        )
        await refreshChats()
        await fetchMessages(chatId: chatId)
    }

    func fetchMessages(chatId: String) async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/chats/messages", query: ["chat_id": chatId]),
           let list = decodeField(json, key: "messages", as: [RemoteMessage].self) {
            let oldCount = remoteMessages[chatId]?.count ?? 0
            remoteMessages[chatId] = list
            if oldCount > 0 && list.count > oldCount, let last = list.last, last.senderId != currentUser?.id {
                SoundEffectEngine.shared.playMessageReceived()
            }
        }
    }

    func sendRemoteMessage(chatId: String, content: String, image: UIImage? = nil) async throws {
        var body: [String: Any] = ["chat_id": chatId, "content": content]
        if let img = image, let b64 = img.resizedBase64JPEG(maxDimension: 1080, quality: 0.78) {
            body["image_base64"] = b64
        }
        let json = try await requestJSON(method: "POST", route: "/chats/messages", body: body)
        if let msg = decodeField(json, key: "message", as: RemoteMessage.self) {
            var list = remoteMessages[chatId] ?? []
            if !list.contains(where: { $0.id == msg.id }) {
                list.append(msg)
                remoteMessages[chatId] = list
            }
            SoundEffectEngine.shared.playMessageSent()
            await refreshChats()
        }
    }

    func reactToMessage(chatId: String, messageId: String, emoji: String) async {
        _ = try? await requestJSON(
            method: "POST",
            route: "/chats/react",
            body: ["message_id": messageId, "emoji": emoji]
        )
        await fetchMessages(chatId: chatId)
    }

    // MARK: - Social Feed (Facebook + Zalo Moment)

    func refreshFeed() async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/feed/posts"),
           let list = decodeField(json, key: "posts", as: [FeedPost].self) {
            feedPosts = list
        }
    }

    func createPost(content: String, image: UIImage? = nil) async throws {
        var body: [String: Any] = ["content": content]
        if let img = image, let b64 = img.resizedBase64JPEG(maxDimension: 1200, quality: 0.8) {
            body["image_base64"] = b64
        }
        _ = try await requestJSON(method: "POST", route: "/feed/posts", body: body)
        await refreshFeed()
        await refreshMe()
    }

    func togglePostLike(postId: String) async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "POST", route: "/feed/like", body: ["post_id": postId]),
           let idx = feedPosts.firstIndex(where: { $0.id == postId }) {
            feedPosts[idx].isLiked = (json["is_liked"] as? Bool) ?? feedPosts[idx].isLiked
            feedPosts[idx].likesCount = (json["likes_count"] as? Int) ?? feedPosts[idx].likesCount
        }
    }

    func fetchComments(postId: String) async -> [PostComment] {
        guard !authToken.isEmpty,
              let json = try? await requestJSON(method: "GET", route: "/feed/comments", query: ["post_id": postId]),
              let list = decodeField(json, key: "comments", as: [PostComment].self) else { return [] }
        return list
    }

    func addComment(postId: String, content: String) async {
        _ = try? await requestJSON(method: "POST", route: "/feed/comment", body: ["post_id": postId, "content": content])
        await refreshFeed()
    }

    // MARK: - Call Signaling

    func sendCallSignal(action: String, callId: String = "", calleeId: String = "", chatId: String = "", isVideo: Bool = false, isGaming: Bool = false) async {
        guard !authToken.isEmpty else { return }
        _ = try? await requestJSON(
            method: "POST",
            route: "/calls/signal",
            body: [
                "action": action,
                "call_id": callId,
                "callee_id": calleeId,
                "chat_id": chatId,
                "is_video": isVideo,
                "is_gaming_mode": isGaming
            ]
        )
    }

    // MARK: - Live TikTok Video Integration (Endless Sliding Window + Zero-Contention Rust Prefetch)

    @Published var isFetchingMoreTikTok = false
    private let tikTokBatchSize = 20
    private let tikTokMaxWindowSize = 50
    private var tikTokFeedRound = 0
    private var recentSeenTikTokIDs: [String] = []
    private static let vnTrendingTopics = [
        "vietnam", "xuhuong", "hai huoc", "nhac remix", "gaming", "du lich",
        "am thuc", "cong nghe", "xe do", "bong da", "lien quan", "chill"
    ]

    private func rememberSeenIDs(_ ids: [String]) {
        for id in ids {
            if !recentSeenTikTokIDs.contains(id) {
                recentSeenTikTokIDs.append(id)
            }
        }
        if recentSeenTikTokIDs.count > 240 {
            recentSeenTikTokIDs.removeFirst(recentSeenTikTokIDs.count - 240)
        }
    }

    func loadTikTokFeed(region: String = "VN", force: Bool = false) async {
        // Chống gọi trùng song song từ GuestMode + MainView + ShortVideoView làm reset ngược về video đầu!
        if isLoadingTikTok { return }
        if !force && !tiktokVideos.isEmpty { return }

        isLoadingTikTok = true
        defer { isLoadingTikTok = false }
        tikTokFeedRound = 0
        recentSeenTikTokIDs.removeAll()

        let rawBatch = await fetchTikTokBatch(region: region, count: tikTokBatchSize, cursor: 0)
        var unique: [TikTokVideo] = []
        var seen = Set<String>()
        for v in rawBatch {
            if seen.insert(v.id).inserted { unique.append(v) }
        }
        // Nếu nguồn feed trả ít hơn 16 video -> đợi 1.1s (tránh 1 req/s TikWM) rồi bổ sung từ xu hướng VN
        if unique.count < 16 {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            if let extra = await fetchDirectTikTokSearch(keyword: "vietnam", count: tikTokBatchSize, cursor: 0) {
                for v in extra where seen.insert(v.id).inserted {
                    unique.append(v)
                    if unique.count >= tikTokBatchSize { break }
                }
            }
        }

        if !unique.isEmpty {
            let initial = Array(unique.prefix(tikTokBatchSize))
            tiktokVideos = initial
            rememberSeenIDs(initial.map(\.id))
            tiktokSourceLabel = "TikTok VN"
            prefetchUpcomingAround(index: 0)
            // Đợi 1.3s tôn trọng rate-limit TikWM rồi tự động tải gối đầu 20 video kế tiếp (sẵn sàng 40 video mượt)
            Task {
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                await appendNextTikTokBatch(region: region)
            }
            return
        }

        if tiktokVideos.isEmpty {
            tiktokVideos = Self.offlineFallbackVideos
            tiktokSourceLabel = "Offline Demo"
        }
    }

    /// Điều phối hàng đợi vô tận trực tiếp bằng lõi Rust `plan_video_window` (không bao giờ hết video & không nghẽn UI).
    func handleTikTokViewed(videoID: String) {
        guard let idx = tiktokVideos.firstIndex(where: { $0.id == videoID }) else { return }

        let plan = planVideoWindow(totalCount: UInt32(tiktokVideos.count), currentIndex: UInt32(idx))

        // 1. Khi lõi Rust báo đã xem qua cửa sổ đầu -> xoá bớt 12 video cũ khỏi RAM & dọn đĩa ngầm <= 50MB
        let dropCount = Int(plan.evictFirstCount)
        if dropCount > 0 && dropCount < tiktokVideos.count {
            let evictedSlice = Array(tiktokVideos.prefix(dropCount))
            let evictedIDs = Set(evictedSlice.map(\.id))
            rememberSeenIDs(evictedSlice.map(\.id))
            tiktokVideos.removeFirst(dropCount)
            CoreBridge.shared.prefetchedVideoIDs.subtract(evictedIDs)
            Task.detached(priority: .utility) {
                _ = clearOldVideoCache(maxSizeMb: 50)
                await MainActor.run {
                    CoreBridge.shared.refreshCacheStats()
                }
            }
        }

        // 2. Tải trước các video KẾ TIẾP (bắt đầu từ idx + 1, tuyệt đối không tranh băng thông với video đang phát!)
        let start = min(tiktokVideos.count, Int(plan.prefetchStart))
        let end = min(tiktokVideos.count, Int(plan.prefetchEnd))
        if start < end {
            let slice = Array(tiktokVideos[start..<end]).map { $0.toRustVideoItem() }
            prefetchVideoQueue(upcomingVideos: slice)
            CoreBridge.shared.refreshCacheStats()
        }

        // 3. Tự tải gối đầu thêm lô video mới từ sớm (hoặc ép mở chỗ trống nếu sát cuối danh sách)
        let currentAdjustedIdx = tiktokVideos.firstIndex(where: { $0.id == videoID }) ?? 0
        if plan.shouldFetchMore || currentAdjustedIdx >= max(0, tiktokVideos.count - 6) {
            let nearEnd = currentAdjustedIdx >= max(0, tiktokVideos.count - 4)
            Task { await appendNextTikTokBatch(region: "VN", forceRoom: nearEnd) }
        }
    }

    func appendNextTikTokBatch(region: String = "VN", forceRoom: Bool = false) async {
        guard !isFetchingMoreTikTok else { return }

        // Đảm bảo luôn có chỗ trống để nối thêm video mới khi cuộn sâu (tránh kẹt trần 50 video)
        if (forceRoom || tiktokVideos.count >= tikTokMaxWindowSize - 4) && tiktokVideos.count > 20 {
            let drop = 12
            let evicted = Array(tiktokVideos.prefix(drop))
            rememberSeenIDs(evicted.map(\.id))
            tiktokVideos.removeFirst(drop)
            CoreBridge.shared.prefetchedVideoIDs.subtract(Set(evicted.map(\.id)))
        }

        let roomLeft = tikTokMaxWindowSize - tiktokVideos.count
        guard roomLeft > 0 else { return }

        isFetchingMoreTikTok = true
        defer { isFetchingMoreTikTok = false }

        tikTokFeedRound += 1
        let targetCount = min(tikTokBatchSize, roomLeft)
        let knownIDs = Set(tiktokVideos.map(\.id)).union(recentSeenTikTokIDs)
        var incoming = await fetchTikTokBatch(region: region, count: tikTokBatchSize, cursor: tikTokFeedRound)

        // Nếu feed trả về ít video mới -> xoay vòng 12 chủ đề xu hướng VN kèm cursor phân trang
        let freshFromFeed = incoming.filter { !knownIDs.contains($0.id) }
        if freshFromFeed.count < min(8, targetCount) {
            let topics = Self.vnTrendingTopics
            let topic = topics[tikTokFeedRound % topics.count]
            let searchCursor = (tikTokFeedRound / topics.count) * 20
            if let extra = await fetchDirectTikTokSearch(keyword: topic, count: tikTokBatchSize, cursor: searchCursor), !extra.isEmpty {
                incoming.append(contentsOf: extra)
            } else {
                // Nếu TikWM vướng giới hạn 1 req/giây -> nghỉ 1.1s rồi thử chủ đề kế tiếp
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                let nextTopic = topics[(tikTokFeedRound + 1) % topics.count]
                if let retryExtra = await fetchDirectTikTokSearch(keyword: nextTopic, count: tikTokBatchSize, cursor: searchCursor) {
                    incoming.append(contentsOf: retryExtra)
                }
            }
        }

        var seen = knownIDs
        var appended: [TikTokVideo] = []
        for v in incoming {
            if !seen.contains(v.id) {
                seen.insert(v.id)
                appended.append(v)
                if appended.count >= targetCount { break }
            }
        }

        // Nếu vẫn thiếu (do đã xem qua hàng trăm video) -> cho phép lấy thêm các video chưa nằm trong cửa sổ hiện tại
        if appended.isEmpty {
            var currentIDs = Set(tiktokVideos.map(\.id))
            for v in incoming {
                if !currentIDs.contains(v.id) {
                    currentIDs.insert(v.id)
                    appended.append(v)
                    if appended.count >= targetCount { break }
                }
            }
        }

        if !appended.isEmpty {
            let finalRoom = max(0, tikTokMaxWindowSize - tiktokVideos.count)
            let safeBatch = Array(appended.prefix(finalRoom))
            if !safeBatch.isEmpty {
                tiktokVideos.append(contentsOf: safeBatch)
                rememberSeenIDs(safeBatch.map(\.id))
            }
        }
    }

    private func prefetchUpcomingAround(index: Int) {
        guard tiktokVideos.count > 1 else { return }
        // Chỉ tải trước từ index + 1 trở đi để nhường 100% băng thông cho video đang phát!
        let start = min(tiktokVideos.count, max(0, index + 1))
        let end = min(tiktokVideos.count, start + 2)
        guard start < end else { return }
        let slice = Array(tiktokVideos[start..<end]).map { $0.toRustVideoItem() }
        prefetchVideoQueue(upcomingVideos: slice)
        CoreBridge.shared.refreshCacheStats()
    }

    private func fetchTikTokBatch(region: String, count: Int, cursor: Int = 0) async -> [TikTokVideo] {
        // 1. Ưu tiên gọi qua Hosting Backend (kèm cursor phân trang xoay vòng chủ đề VN)
        if let json = try? await requestJSON(
            method: "GET",
            route: "/tiktok/feed",
            query: ["region": region, "count": "\(count)", "cursor": "\(cursor)"],
            authenticated: false
        ),
           let list = decodeField(json, key: "videos", as: [TikTokVideo].self),
           !list.isEmpty {
            return list
        }
        // 2. Fallback trực tiếp TikWM API từ iPhone
        if cursor > 0 {
            let topics = Self.vnTrendingTopics
            let topic = topics[cursor % topics.count]
            let offset = (cursor / topics.count) * 20
            if let searched = await fetchDirectTikTokSearch(keyword: topic, count: count, cursor: offset), !searched.isEmpty {
                return searched
            }
        }
        if let direct = await fetchDirectTikTokFeed(region: region, count: count), !direct.isEmpty {
            return direct
        }
        return []
    }

    func searchTikTok(keyword: String) async {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            await loadTikTokFeed()
            return
        }
        isLoadingTikTok = true
        defer { isLoadingTikTok = false }

        if let json = try? await requestJSON(method: "GET", route: "/tiktok/search", query: ["q": trimmed, "count": "20"], authenticated: false),
           let list = decodeField(json, key: "videos", as: [TikTokVideo].self),
           !list.isEmpty {
            tiktokVideos = list
            tiktokSourceLabel = "#\(trimmed)"
            prefetchUpcomingAround(index: 0)
            return
        }

        if let direct = await fetchDirectTikTokSearch(keyword: trimmed, count: 20), !direct.isEmpty {
            tiktokVideos = direct
            tiktokSourceLabel = "#\(trimmed)"
            prefetchUpcomingAround(index: 0)
        }
    }

    func resolveTikTokURL(_ rawURL: String) async throws -> TikTokVideo {
        let clean = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let json = try? await requestJSON(method: "POST", route: "/tiktok/resolve", body: ["url": clean], authenticated: false),
           let vid = decodeField(json, key: "video", as: TikTokVideo.self) {
            tiktokVideos.insert(vid, at: 0)
            tiktokSourceLabel = "TikTok HD"
            prefetchUpcomingAround(index: 0)
            return vid
        }

        var comps = URLComponents(string: "https://www.tikwm.com/api/")
        comps?.queryItems = [URLQueryItem(name: "url", value: clean), URLQueryItem(name: "hd", value: "1")]
        if let url = comps?.url,
           let (data, _) = try? await URLSession.shared.data(from: url),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let item = root["data"] as? [String: Any],
           let vid = parseDirectTikWM(item) {
            tiktokVideos.insert(vid, at: 0)
            tiktokSourceLabel = "TikTok HD"
            prefetchUpcomingAround(index: 0)
            return vid
        }
        throw APIError.message("Không đọc được video từ link TikTok này. Hãy kiểm tra link công khai!")
    }

    /// Tải bình luận thật của video TikTok (ưu tiên từ hosting nexusaivn.site, dự phòng gọi trực tiếp TikWM).
    func fetchTikTokComments(videoId: String) async -> [TikTokComment] {
        if let json = try? await requestJSON(method: "GET", route: "/tiktok/comments", query: ["video_id": videoId], authenticated: false),
           let list = decodeField(json, key: "comments", as: [TikTokComment].self),
           !list.isEmpty {
            return list
        }

        let rawId = videoId.replacingOccurrences(of: "tt_", with: "")
        guard let url = URL(string: "https://www.tikwm.com/api/comment/list?url=\(rawId)&count=25"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              let arr = dataObj["comments"] as? [[String: Any]] else {
            return []
        }

        return arr.compactMap { c in
            let text = (c["text"] as? String) ?? ""
            guard !text.isEmpty else { return nil }
            let u = c["user"] as? [String: Any] ?? [:]
            var av = (u["avatar"] as? String) ?? ""
            if av.hasPrefix("/") { av = "https://www.tikwm.com" + av }
            return TikTokComment(
                id: "ttc_\((c["id"] as? String) ?? UUID().uuidString)",
                authorName: (u["nickname"] as? String) ?? (u["unique_id"] as? String) ?? "Người dùng TikTok",
                authorUsername: (u["unique_id"] as? String) ?? "tiktok",
                authorAvatar: av,
                content: text,
                likesCount: (c["digg_count"] as? Int) ?? 0,
                timestamp: Int64((c["create_time"] as? Int) ?? Int(Date().timeIntervalSince1970)),
                source: "tiktok"
            )
        }
    }

    /// Đăng bình luận mới lên video TikTok (lưu trên hosting nexusaivn.site).
    func postTikTokComment(videoId: String, content: String) async -> TikTokComment? {
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let authorName = currentUser?.displayName ?? "Bạn"
        if let json = try? await requestJSON(
            method: "POST",
            route: "/tiktok/comments",
            body: ["video_id": videoId, "content": clean, "author_name": authorName],
            authenticated: !authToken.isEmpty
        ), let cmt = decodeField(json, key: "comment", as: TikTokComment.self) {
            return cmt
        }
        return TikTokComment(
            id: "local_\(UUID().uuidString.prefix(8))",
            authorName: authorName,
            authorUsername: currentUser?.username ?? "local_user",
            authorAvatar: currentUser?.avatarUrl ?? "",
            content: clean,
            likesCount: 1,
            timestamp: Int64(Date().timeIntervalSince1970),
            source: "superapp"
        )
    }

    private func fetchDirectTikTokFeed(region: String, count: Int = 20) async -> [TikTokVideo]? {
        guard let url = URL(string: "https://www.tikwm.com/api/feed/list?region=\(region)&count=\(count)"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = root["data"] as? [[String: Any]] else { return nil }
        return arr.compactMap(parseDirectTikWM)
    }

    private func fetchDirectTikTokSearch(keyword: String, count: Int = 20, cursor: Int = 0) async -> [TikTokVideo]? {
        var comps = URLComponents(string: "https://www.tikwm.com/api/feed/search")
        comps?.queryItems = [
            URLQueryItem(name: "keywords", value: keyword),
            URLQueryItem(name: "count", value: "\(count)"),
            URLQueryItem(name: "cursor", value: "\(max(0, cursor))")
        ]
        guard let url = comps?.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              let arr = dataObj["videos"] as? [[String: Any]] else { return nil }
        return arr.compactMap(parseDirectTikWM)
    }

    private func parseDirectTikWM(_ item: [String: Any]) -> TikTokVideo? {
        // Ưu tiên luồng MP4 H.264 720p CDN nhanh (`play` ~2MB faststart) trước `wmplay`/`hdplay` (HEVC gốc 30MB gây giật lag)
        var play = (item["play"] as? String) ?? (item["wmplay"] as? String) ?? (item["hdplay"] as? String) ?? ""
        guard !play.isEmpty else { return nil }
        if play.hasPrefix("/") { play = "https://www.tikwm.com" + play }
        var cover = (item["cover"] as? String) ?? ""
        if cover.hasPrefix("/") { cover = "https://www.tikwm.com" + cover }

        let author = item["author"] as? [String: Any] ?? [:]
        let uid = (author["unique_id"] as? String) ?? "tiktok_vn"
        let nick = (author["nickname"] as? String) ?? uid
        var avatar = (author["avatar"] as? String) ?? ""
        if avatar.hasPrefix("/") { avatar = "https://www.tikwm.com" + avatar }

        let music = item["music_info"] as? [String: Any] ?? [:]
        let musicTitle = (music["title"] as? String) ?? "Âm thanh gốc - \(nick)"
        let rawId = (item["video_id"] as? String) ?? (item["id"] as? String) ?? UUID().uuidString

        return TikTokVideo(
            id: "tt_\(rawId)",
            playUrl: play,
            coverUrl: cover,
            authorUsername: "@\(uid.replacingOccurrences(of: "@", with: ""))",
            authorName: nick,
            authorAvatar: avatar,
            title: (item["title"] as? String) ?? "Video thịnh hành TikTok",
            musicTitle: musicTitle,
            likesCount: (item["digg_count"] as? Int) ?? 0,
            commentsCount: (item["comment_count"] as? Int) ?? 0,
            sharesCount: (item["share_count"] as? Int) ?? 0
        )
    }

    private static let offlineFallbackVideos: [TikTokVideo] = [
        TikTokVideo(
            id: "reel_01",
            playUrl: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerBlazes.mp4",
            coverUrl: "",
            authorUsername: "@superapp.vn",
            authorName: "SuperApp Rust Core",
            authorAvatar: "",
            title: "Lõi Rust tự tải sẵn video vào bộ nhớ đệm đĩa — vuốt 0ms!",
            musicTitle: "Âm thanh gốc · SuperApp VN",
            likesCount: 2450,
            commentsCount: 120,
            sharesCount: 310
        )
    ]

    // MARK: - Background Poller (Cuộc gọi CallKit đến + Lời mời kết bạn)

    private func startBackgroundPoller() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.pollIncomingCall()
            }
        }
    }

    private func pollIncomingCall() async {
        guard !authToken.isEmpty, !CoreBridge.shared.isInCall else { return }
        if let json = try? await requestJSON(method: "GET", route: "/calls/poll"),
           let signal = decodeField(json, key: "incoming_call", as: IncomingCallSignal.self),
           !handledCallIDs.contains(signal.callId) {
            handledCallIDs.insert(signal.callId)
            CoreBridge.shared.receiveSystemIncomingCall(
                callId: signal.callId,
                callerName: "\(signal.callerName) (@\(signal.callerUsername))",
                video: signal.isVideo,
                gamingVoice: signal.isGamingMode
            )
        }
    }
}
