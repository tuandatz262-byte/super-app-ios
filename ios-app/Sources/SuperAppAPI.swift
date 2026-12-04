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

/// Quản lý phiên đăng nhập, tài khoản Gmail/OTP, bạn bè @user, nhóm chat, bảng tin,
/// tín hiệu cuộc gọi CallKit và nguồn video TikTok trực tiếp từ hosting x10Hosting.
@MainActor
final class AppSessionStore: ObservableObject {
    static let shared = AppSessionStore()

    @Published var apiBaseURL: String {
        didSet {
            UserDefaults.standard.set(apiBaseURL, forKey: "superapp_api_base_url")
        }
    }
    @Published var authToken: String {
        didSet {
            UserDefaults.standard.set(authToken, forKey: "superapp_auth_token")
        }
    }
    @Published var currentUser: UserProfile?
    @Published var isGuestLocalMode: Bool = false

    // Dữ liệu mạng xã hội đồng bộ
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
    @Published var serverHealthLabel: String = "Chưa kiểm tra"

    private var pollTimer: Timer?
    private var handledCallIDs: Set<String> = []

    var isSignedIn: Bool {
        (!authToken.isEmpty && currentUser != nil) || isGuestLocalMode
    }

    private init() {
        self.apiBaseURL = UserDefaults.standard.string(forKey: "superapp_api_base_url") ?? "https://nexusaivn.site/superapp-api"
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
                email: "local@superapp.vn",
                username: "local_player",
                displayName: "Khách Local-First",
                avatarUrl: "",
                coverUrl: "",
                bio: "Chế độ Local-First SQLite WAL (chưa đăng nhập hosting)",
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

    // MARK: - Low-level HTTP Helper

    private func endpointURL(route: String, query: [String: String] = [:]) -> URL? {
        let base = apiBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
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
            throw APIError.message("Địa chỉ Server API không hợp lệ.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated && !authToken.isEmpty {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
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
        throw APIError.message("Server phản hồi lỗi (HTTP \(httpCode)). Kiểm tra lại hosting \(apiBaseURL).")
    }

    private func decodeField<T: Decodable>(_ dict: [String: Any], key: String, as type: T.Type) -> T? {
        guard let raw = dict[key],
              let data = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Auth & Gmail OTP

    func checkHealth() async {
        do {
            let json = try await requestJSON(method: "GET", route: "/health", authenticated: false)
            let smtpReady = (json["smtp_ready"] as? Bool) ?? false
            let users = (json["users"] as? Int) ?? 0
            serverHealthLabel = smtpReady
                ? "Online · Gmail OTP Sẵn sàng (\(users) users)"
                : "Online · Chưa điền Gmail SMTP (\(users) users)"
        } catch {
            serverHealthLabel = "Chưa kết nối hosting"
        }
    }

    func requestRegisterOTP(email: String, username: String, displayName: String, password: String) async throws -> String {
        let json = try await requestJSON(
            method: "POST",
            route: "/auth/request-otp",
            body: [
                "email": email,
                "username": username,
                "display_name": displayName,
                "password": password
            ],
            authenticated: false
        )
        return (json["message"] as? String) ?? "Đã gửi mã OTP 6 số tới Gmail của bạn!"
    }

    func verifyRegisterOTP(email: String, otp: String) async throws {
        let json = try await requestJSON(
            method: "POST",
            route: "/auth/verify-otp",
            body: ["email": email, "otp": otp],
            authenticated: false
        )
        guard let token = json["token"] as? String,
              let user = decodeField(json, key: "user", as: UserProfile.self) else {
            throw APIError.message("Phản hồi xác thực không hợp lệ.")
        }
        isGuestLocalMode = false
        authToken = token
        persistCurrentUser(user)
        await syncAllAfterLogin()
    }

    func login(identifier: String, password: String) async throws {
        let json = try await requestJSON(
            method: "POST",
            route: "/auth/login",
            body: ["identifier": identifier, "password": password],
            authenticated: false
        )
        guard let token = json["token"] as? String,
              let user = decodeField(json, key: "user", as: UserProfile.self) else {
            throw APIError.message("Phản hồi đăng nhập không hợp lệ.")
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

    // MARK: - Live TikTok Video Integration (Sliding Window: 20 -> +20 -> Xoá 20 cũ, giới hạn an toàn 50 video)

    private var isFetchingMoreTikTok = false
    private let tikTokBatchSize = 20
    private let tikTokMaxWindowSize = 50
    private var tikTokFeedRound = 0
    private var recentSeenTikTokIDs: [String] = []

    private func rememberSeenIDs(_ ids: [String]) {
        for id in ids {
            if !recentSeenTikTokIDs.contains(id) {
                recentSeenTikTokIDs.append(id)
            }
        }
        if recentSeenTikTokIDs.count > 200 {
            recentSeenTikTokIDs.removeFirst(recentSeenTikTokIDs.count - 200)
        }
    }

    func loadTikTokFeed(region: String = "VN") async {
        isLoadingTikTok = true
        defer { isLoadingTikTok = false }
        tikTokFeedRound = 0
        recentSeenTikTokIDs.removeAll()

        let batch = await fetchTikTokBatch(region: region, count: tikTokBatchSize)
        if !batch.isEmpty {
            let initial = Array(batch.prefix(tikTokBatchSize))
            tiktokVideos = initial
            rememberSeenIDs(initial.map(\.id))
            tiktokSourceLabel = "TikTok VN"
            prefetchUpcomingAround(index: 0)
            // Tự động tải ngầm thêm 20 video kế tiếp để sẵn sàng 40 video mượt mà (luôn <= 50)
            Task { await appendNextTikTokBatch(region: region) }
            return
        }

        if tiktokVideos.isEmpty {
            tiktokVideos = Self.offlineFallbackVideos
            tiktokSourceLabel = "Offline Demo"
        }
    }

    /// Gọi mỗi khi người dùng lướt video:
    /// 1) Pre-fetch tối đa 3 video kế tiếp vào Rust Cache (tự giữ <= 50 MB đĩa).
    /// 2) Khi xem hết 20 video đầu (đã sang video thứ 22) -> xoá sạch 20 video cũ nhất trong RAM & dọn cache đĩa!
    /// 3) Khi danh sách <= 30 hoặc gần cuối (còn <= 8 video) -> tự tải thêm 20 video mới (giới hạn chắc chắn <= 50 video).
    func handleTikTokViewed(videoID: String) {
        guard let idx = tiktokVideos.firstIndex(where: { $0.id == videoID }) else { return }

        // 1. Chỉ tải trước tối đa 3 video kế tiếp để không tốn RAM/mạng
        prefetchUpcomingAround(index: idx)

        // 2. Khi đã xem xong trọn vẹn 20 video đầu (đang ở index >= 21 để chừa 1 video lùi an toàn) -> xoá 20 video cũ nhất
        if idx >= tikTokBatchSize + 1 && tiktokVideos.count >= tikTokBatchSize + 2 {
            let evictedSlice = Array(tiktokVideos.prefix(tikTokBatchSize))
            let evictedIDs = Set(evictedSlice.map(\.id))
            rememberSeenIDs(evictedSlice.map(\.id))
            tiktokVideos.removeFirst(tikTokBatchSize)
            CoreBridge.shared.prefetchedVideoIDs.subtract(evictedIDs)
            _ = clearOldVideoCache(maxSizeMb: 50)
            CoreBridge.shared.refreshCacheStats()
        }

        // 3. Tự tải thêm 20 video mới khi vừa dọn xong 20 video cũ (còn <= 30) hoặc gần cuối (<= 8 video)
        if let updatedIdx = tiktokVideos.firstIndex(where: { $0.id == videoID }),
           tiktokVideos.count < tikTokMaxWindowSize,
           (tiktokVideos.count <= tikTokBatchSize + 10 || updatedIdx >= tiktokVideos.count - 8) {
            Task { await appendNextTikTokBatch(region: "VN") }
        }
    }

    func appendNextTikTokBatch(region: String = "VN") async {
        guard !isFetchingMoreTikTok else { return }
        let roomLeft = tikTokMaxWindowSize - tiktokVideos.count
        guard roomLeft > 0 else { return }

        isFetchingMoreTikTok = true
        defer { isFetchingMoreTikTok = false }

        tikTokFeedRound += 1
        let targetCount = min(tikTokBatchSize, roomLeft)
        let knownIDs = Set(tiktokVideos.map(\.id)).union(recentSeenTikTokIDs)
        var incoming = await fetchTikTokBatch(region: region, count: tikTokBatchSize)

        // Nếu feed trả về nhiều video trùng -> kéo thêm theo từ khoá xu hướng VN để luôn đủ video mới
        let freshFromFeed = incoming.filter { !knownIDs.contains($0.id) }
        if freshFromFeed.count < min(8, targetCount) {
            let trendingTopics = ["vietnam", "hai huoc", "nhac remix", "gaming", "du lich", "am thuc", "cong nghe", "xe do", "bong da"]
            let topic = trendingTopics[tikTokFeedRound % trendingTopics.count]
            if let extra = await fetchDirectTikTokSearch(keyword: topic, count: tikTokBatchSize) {
                incoming.append(contentsOf: extra)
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

        // Nếu vẫn thiếu (do đã xem rất nhiều) -> cho phép lấy thêm các video chưa có trong danh sách hiện tại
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
        guard !tiktokVideos.isEmpty else { return }
        let start = max(0, index)
        let end = min(tiktokVideos.count, start + 3)
        let slice = Array(tiktokVideos[start..<end]).map { $0.toRustVideoItem() }
        prefetchVideoQueue(upcomingVideos: slice)
        CoreBridge.shared.refreshCacheStats()
    }

    private func fetchTikTokBatch(region: String, count: Int) async -> [TikTokVideo] {
        // 1. Ưu tiên gọi qua Hosting Backend
        if let json = try? await requestJSON(method: "GET", route: "/tiktok/feed", query: ["region": region, "count": "\(count)"], authenticated: false),
           let list = decodeField(json, key: "videos", as: [TikTokVideo].self),
           !list.isEmpty {
            return list
        }
        // 2. Fallback trực tiếp TikWM API từ iPhone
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

    private func fetchDirectTikTokSearch(keyword: String, count: Int = 20) async -> [TikTokVideo]? {
        var comps = URLComponents(string: "https://www.tikwm.com/api/feed/search")
        comps?.queryItems = [URLQueryItem(name: "keywords", value: keyword), URLQueryItem(name: "count", value: "\(count)")]
        guard let url = comps?.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              let arr = dataObj["videos"] as? [[String: Any]] else { return nil }
        return arr.compactMap(parseDirectTikWM)
    }

    private func parseDirectTikWM(_ item: [String: Any]) -> TikTokVideo? {
        var play = (item["play"] as? String) ?? (item["hdplay"] as? String) ?? ""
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
